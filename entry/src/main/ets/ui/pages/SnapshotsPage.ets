import { AppContext } from '../../app/AppContext';
import { SnapshotInfo, VmSessionState, VmSnapshot } from '../../domain/Models';
import { Theme } from '../../theme/Theme';
import { Format } from '../../util/Format';
import { FileUtil } from '../../storage/FileUtil';
import { PageKind } from '../Navigation';
import {
  AppIcon,
  ButtonTone,
  CircleButton,
  KeyValueRow,
  PageHeader,
  PillButton,
  SegmentBar
} from '../components/Basic';

@Component
export struct SnapshotsPage {
  @Prop @Watch('onNavTokenChanged') navToken: number = 0;
  @Prop @Watch('onActiveChanged') activeId: string = '';
  @Prop compact: boolean = false;
  @Prop shortScreen: boolean = false;
  @Prop sizeClass: number = 0;
  onNavigate: (kind: PageKind) => void = () => {
  };

  @State private snapshots: Array<VmSnapshot> = [];
  @State private items: Array<SnapshotInfo> = [];
  @State private selectedIndex: number = 0;
  @State private vmName: string = '';
  @State private capacityBytes: number = 0;
  @State private totalBytes: number = 0;
  @State private todayCount: number = 0;
  @State private statusText: string = '';
  @State private compareVisible: boolean = false;
  @State private compareNewName: string = '—';
  @State private compareNewTime: string = '—';
  @State private compareNewSize: string = '—';
  @State private compareOldName: string = '—';
  @State private compareOldTime: string = '—';
  @State private compareOldSize: string = '—';
  @State private compareDeltaTime: string = '时间差：—';
  @State private compareDeltaSize: string = '大小差：—';
  @State private compareKindNote: string = '类型：—';

  aboutToAppear(): void {
    this.refresh();
  }

  onNavTokenChanged(): void {
    this.refresh();
  }

  onActiveChanged(): void {
    this.refresh();
  }

  private async refresh(): Promise<void> {
    const repository = AppContext.repository;
    if (repository === null) {
      return;
    }
    try {
      const activeId = AppContext.activeId;
      if (activeId.length === 0) {
        this.snapshots = [];
        this.items = [];
        this.vmName = '';
        this.statusText = '请先在「虚拟机」页面选择一台虚拟机。';
        return;
      }
      const record = await repository.get(activeId);
      this.vmName = record === null ? '' : record.name;
      let capacity = 0;
      if (record !== null) {
        for (let i = 0; i < record.disks.length; i++) {
          capacity += record.disks[i].sizeBytes;
        }
      }
      this.capacityBytes = capacity;
      const snapshots = await repository.listSnapshots(activeId);
      const items: Array<SnapshotInfo> = [];
      let total = 0;
      let today = 0;
      for (let i = 0; i < snapshots.length; i++) {
        const snapshot = snapshots[i];
        const info = new SnapshotInfo();
        info.id = snapshot.id;
        info.name = snapshot.name;
        info.vmName = this.vmName;
        info.created = Format.dateTime(snapshot.createdAt);
        info.size = Format.formatBytes(snapshot.sizeBytes);
        info.kind = FileUtil.exists(snapshot.statePath) ? '完整' : '冷快照';
        info.sequence = (i + 1) < 10 ? '0' + (i + 1).toString() : (i + 1).toString();
        info.isCurrent = i === 0;
        info.createdAt = snapshot.createdAt;
        info.sizeBytes = snapshot.sizeBytes;
        items.push(info);
        total += snapshot.sizeBytes;
        if (Format.isToday(snapshot.createdAt)) {
          today += 1;
        }
      }
      this.snapshots = snapshots;
      this.items = items;
      this.totalBytes = total;
      this.todayCount = today;
      if (this.selectedIndex >= items.length) {
        this.selectedIndex = 0;
      }
      this.statusText = '';
    } catch (error) {
      this.statusText = '加载失败：' + AppContext.messageOf(error as Object);
    }
  }

  private selected(): SnapshotInfo | null {
    return this.selectedIndex >= 0 && this.selectedIndex < this.items.length
      ? this.items[this.selectedIndex] : null;
  }

  private selectedSnapshot(): VmSnapshot | null {
    return this.selectedIndex >= 0 && this.selectedIndex < this.snapshots.length
      ? this.snapshots[this.selectedIndex] : null;
  }

  private subtitle(): string {
    if (this.snapshots.length === 0) {
      return '还没有快照 · 冷快照只包含磁盘 overlay';
    }
    return this.items.length.toString() + ' 个可恢复点 · 占用 ' +
      Format.formatBytes(this.totalBytes) + ' · 最近 ' +
      Format.dateTime(this.snapshots[0].createdAt);
  }

  private async createSnapshot(): Promise<void> {
    const session = AppContext.sessions.find(AppContext.activeId);
    if (session === null) {
      this.statusText = '请先选择并停止一台虚拟机。';
      return;
    }
    if (session.state !== VmSessionState.STOPPED) {
      this.statusText = '请先在控制台停止虚拟机，再创建冷快照。';
      return;
    }
    try {
      const record = await AppContext.requireRepository().get(session.id);
      if (record === null) {
        this.statusText = '虚拟机记录不存在。';
        return;
      }
      await AppContext.requireSnapshots().create(record, session,
        '快照 ' + Format.dateTime(Date.now()));
      await this.refresh();
      this.statusText = '快照已创建。';
    } catch (error) {
      this.statusText = '创建失败：' + AppContext.messageOf(error as Object);
    }
  }

  private async restoreSnapshot(): Promise<void> {
    const snapshot = this.selectedSnapshot();
    if (snapshot === null) {
      this.statusText = '请先选择一个快照。';
      return;
    }
    const session = AppContext.sessions.find(snapshot.vmId);
    if (session !== null && session.state !== VmSessionState.STOPPED) {
      this.statusText = '请先停止目标虚拟机，再恢复快照。';
      return;
    }
    try {
      const fullState = FileUtil.exists(snapshot.statePath);
      const restored = await AppContext.restoreSnapshot(snapshot);
      await this.refresh();
      this.statusText = restored
        ? '已恢复完整快照；控制台会自动恢复内存状态。'
        : '已恢复磁盘 overlay；重启控制台后会从恢复后的磁盘启动。';
      if (fullState && !restored) {
        this.statusText = '已恢复磁盘 overlay；该快照不含内存状态。';
      }
    } catch (error) {
      this.statusText = '恢复失败：' + AppContext.messageOf(error as Object);
    }
  }

  private async copySnapshot(): Promise<void> {
    const snapshot = this.selectedSnapshot();
    if (snapshot === null) {
      this.statusText = '请先选择一个快照。';
      return;
    }
    const record = await AppContext.requireRepository().get(snapshot.vmId);
    if (record === null) {
      this.statusText = '快照对应的虚拟机不存在。';
      return;
    }
    try {
      await AppContext.requireSnapshots().copy(snapshot, record);
      await this.refresh();
      this.statusText = '快照副本已创建。';
    } catch (error) {
      this.statusText = '复制失败：' + AppContext.messageOf(error as Object);
    }
  }

  private async deleteSnapshot(): Promise<void> {
    const snapshot = this.selectedSnapshot();
    if (snapshot === null) {
      this.statusText = '请先选择一个快照。';
      return;
    }
    try {
      await AppContext.requireSnapshots().delete(snapshot);
      await this.refresh();
      this.statusText = '快照已删除。';
    } catch (error) {
      this.statusText = '删除失败：' + AppContext.messageOf(error as Object);
    }
  }

  private async cleanup(): Promise<void> {
    if (this.snapshots.length <= 5) {
      this.statusText = '没有需要清理的旧快照。';
      return;
    }
    try {
      let removed = 0;
      for (let i = 5; i < this.snapshots.length; i++) {
        await AppContext.requireSnapshots().delete(this.snapshots[i]);
        removed += 1;
      }
      await this.refresh();
      this.statusText = '已清理 ' + removed.toString() + ' 个旧快照。';
    } catch (error) {
      this.statusText = '清理失败：' + AppContext.messageOf(error as Object);
    }
  }

  private openCompare(): void {
    this.compareVisible = true;
    if (this.snapshots.length < 2) {
      this.compareNewName = '—';
      this.compareNewTime = '—';
      this.compareNewSize = '—';
      this.compareOldName = '—';
      this.compareOldTime = '—';
      this.compareOldSize = '—';
      this.compareDeltaTime = '需要至少 2 个快照才能比较。';
      this.compareDeltaSize = '';
      this.compareKindNote = '';
      return;
    }
    const newer = this.snapshots[0];
    const older = this.snapshots[1];
    const newerItem = this.items[0];
    const olderItem = this.items[1];
    this.compareNewName = newerItem.name;
    this.compareNewTime = Format.dateTimeFull(newer.createdAt);
    this.compareNewSize = Format.formatBytes(newer.sizeBytes) + ' · ' + newerItem.kind;
    this.compareOldName = olderItem.name;
    this.compareOldTime = Format.dateTimeFull(older.createdAt);
    this.compareOldSize = Format.formatBytes(older.sizeBytes) + ' · ' + olderItem.kind;
    const delta = Math.abs(newer.createdAt - older.createdAt);
    this.compareDeltaTime = '时间差：' + Format.uptime(delta / 1000);
    const sizeDelta = newer.sizeBytes - older.sizeBytes;
    this.compareDeltaSize = '大小差：' + (sizeDelta >= 0 ? '+' : '-') +
      Format.formatBytes(Math.abs(sizeDelta));
    this.compareKindNote = '类型：新 ' + newerItem.kind + ' / 旧 ' + olderItem.kind;
  }

  private wideLayout(): boolean {
    return this.sizeClass >= 2 || (this.sizeClass >= 1 && !this.shortScreen);
  }

  @Builder
  headerActions() {
    Row({ space: 8 }) {
      if (this.wideLayout()) {
        PillButton({
          label: '比较',
          icon: 'git-fork',
          tone: ButtonTone.GHOST,
          onTap: () => this.openCompare()
        })
      }
      PillButton({
        label: '创建快照',
        icon: 'camera',
        tone: ButtonTone.PRIMARY,
        onTap: () => {
          this.createSnapshot();
        }
      })
    }
  }

  private statIcon(kind: number): string {
    if (kind === 0) {
      return 'camera';
    }
    return kind === 1 ? 'hard-drive' : 'history';
  }

  private statIconBg(kind: number): string {
    if (kind === 0 || kind === 2) {
      return Theme.accentSoft;
    }
    return '#E8EEF7';
  }

  private statIconColor(kind: number): string {
    if (kind === 0) {
      return Theme.accentDeep;
    }
    return kind === 1 ? '#48627C' : Theme.accent;
  }

  private statLabel(kind: number): string {
    if (kind === 0) {
      return '快照总数';
    }
    return kind === 1 ? '占用空间' : '最近可恢复点';
  }

  private statValue(kind: number): string {
    if (kind === 0) {
      return this.items.length.toString();
    }
    if (kind === 1) {
      return Format.splitSize(this.totalBytes)[0];
    }
    return this.snapshots.length > 0 ? Format.dateTime(this.snapshots[0].createdAt) : '暂无快照';
  }

  private statUnit(kind: number): string {
    if (kind === 0) {
      return '个';
    }
    return kind === 1 ? Format.splitSize(this.totalBytes)[1] : '';
  }

  private statHint(kind: number): string {
    if (kind === 0) {
      return '今天新增 ' + this.todayCount.toString() + ' 个';
    }
    if (kind === 1) {
      if (this.capacityBytes <= 0) {
        return '尚未配置磁盘';
      }
      const percent = Math.round(this.totalBytes / this.capacityBytes * 100);
      return percent > 100 ? '含内存状态，已超过磁盘容量'
        : '约占虚拟磁盘的 ' + percent.toString() + '%';
    }
    return this.snapshots.length > 0
      ? this.vmName + ' · ' + this.snapshots[0].name
      : '停止虚拟机后可创建';
  }

  @Builder
  statCard(kind: number) {
    Row() {
      Column() {
        AppIcon({
          kind: this.statIcon(kind),
          iconSize: 19,
          iconColor: this.statIconColor(kind)
        })
      }
      .width(42)
      .height(42)
      .borderRadius(14)
      .backgroundColor(this.statIconBg(kind))
      .justifyContent(FlexAlign.Center)

      Column({ space: 2 }) {
        Text(this.statLabel(kind))
          .fontSize(10)
          .fontColor(Theme.muted)
        Row({ space: 5 }) {
          Text(this.statValue(kind))
            .fontSize(24)
            .fontColor(Theme.ink)
            .letterSpacing(-0.6)
          if (this.statUnit(kind).length > 0) {
            Text(this.statUnit(kind))
              .fontSize(11)
              .fontColor(Theme.muted)
              .margin({ bottom: 4 })
          }
        }
        .alignItems(VerticalAlign.Bottom)
        Text(this.statHint(kind))
          .fontSize(9)
          .fontColor(Theme.muted)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 12 })
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .layoutWeight(1)
    .height(92)
  }

  @Builder
  timelineRow(item: SnapshotInfo, index: number) {
    Row() {
      Column() {
        Text('')
          .width(1)
          .height('100%')
          .backgroundColor('#213A57')
        Circle({ width: 9, height: 9 })
          .fill(item.isCurrent ? Theme.lime : '#5A5D63')
      }
      .width(20)
      .height('100%')
      .justifyContent(FlexAlign.Center)

      Column({ space: 3 }) {
        Row({ space: 7 }) {
          Text(item.name)
            .fontSize(12.5)
            .fontColor(Theme.onDark)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (item.isCurrent) {
            Text('当前')
              .fontSize(8.5)
              .fontColor('#1D4ED8')
              .backgroundColor(Theme.accentSoft)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(999)
          }
        }
        Row({ space: 8 }) {
          Text(item.vmName)
            .fontSize(9.5)
            .fontColor(Theme.onDarkMuted)
          Text('·')
            .fontSize(9.5)
            .fontColor(Theme.onDarkFaint)
          Text(item.created)
            .fontSize(9.5)
            .fontColor(Theme.onDarkFaint)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 8 })

      Column({ space: 3 }) {
        Text(item.size)
          .fontSize(11)
          .fontColor(Theme.onDark)
        Text(item.kind)
          .fontSize(8.5)
          .fontColor(Theme.onDarkMuted)
          .backgroundColor('#22FFFFFF')
          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
          .borderRadius(999)
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .height(78)
    .padding({ left: 4, right: 8 })
    .borderRadius(14)
    .backgroundColor(index === this.selectedIndex ? '#1E3550' : Color.Transparent)
    .onClick(() => {
      this.selectedIndex = index;
    })
  }

  @Builder
  timelineCard() {
    Column() {
      Row() {
        Text('快照时间线')
          .fontSize(16)
          .fontColor(Theme.onDark)
        Text(this.items.length.toString() + ' 个')
          .fontSize(10)
          .fontColor(Theme.onDarkMuted)
          .backgroundColor('#22FFFFFF')
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(999)
          .margin({ left: 10 })
        Blank()
        CircleButton({
          icon: 'refresh-cw',
          buttonSize: 30,
          dark: true,
          iconColor: Theme.onDarkMuted,
          onTap: () => {
            this.refresh();
          }
        })
      }
      .width('100%')

      if (this.items.length === 0) {
        Column({ space: 8 }) {
          AppIcon({ kind: 'camera', iconSize: 26, iconColor: Theme.onDarkFaint })
          Text('当前虚拟机暂无快照')
            .fontSize(12)
            .fontColor(Theme.onDarkMuted)
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.items, (item: SnapshotInfo, index: number) => {
            ListItem() {
              this.timelineRow(item, index)
            }
          }, (item: SnapshotInfo) => item.id + '|' + item.kind + '|' + item.size)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .margin({ top: 8 })
      }

      Row() {
        Text('完整快照含磁盘 + 内存状态；冷快照仅磁盘 overlay')
          .fontSize(9)
          .fontColor(Theme.onDarkFaint)
          .layoutWeight(1)
        PillButton({
          label: '清理旧快照',
          icon: 'trash-2',
          tone: ButtonTone.DARK,
          compact: true,
          onTap: () => {
            this.cleanup();
          }
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 6 })
    }
    .padding({ left: 18, right: 18, top: 14, bottom: 12 })
    .borderRadius(28)
    .backgroundColor(Theme.charcoal)
    .shadow({ radius: 26, color: '#24101828', offsetX: 0, offsetY: 12 })
    .layoutWeight(this.wideLayout() ? 1 : 0)
    .width('100%')
    .height(this.wideLayout() ? 600 : (this.shortScreen ? 300 : 420))
  }

  @Builder
  detailCard() {
    Column() {
      Row() {
        Text('快照详情')
          .fontSize(10)
          .fontColor(Theme.steelInkMuted)
        Blank()
        if (this.selected() !== null) {
          Text('#' + (this.selected() as SnapshotInfo).sequence + ' · ' +
            (this.selected() as SnapshotInfo).kind)
            .fontSize(9)
            .fontColor(Theme.steelInk)
            .backgroundColor('#26FFFFFF')
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(999)
        }
      }
      .width('100%')

      if (this.selected() !== null) {
        Column({ space: 2 }) {
          Text((this.selected() as SnapshotInfo).name)
            .fontSize(18)
            .fontColor(Theme.steelInk)
            .maxLines(2)
          Text((this.selected() as SnapshotInfo).vmName)
            .fontSize(10)
            .fontColor(Theme.steelInkMuted)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .margin({ top: 10 })

        Column({ space: 8 }) {
          KeyValueRow({
            label: '创建时间',
            valueText: Format.dateTimeFull((this.selected() as SnapshotInfo).createdAt),
            labelColor: Theme.steelInkMuted,
            valueColor: Theme.steelInk,
            compact: true
          })
          KeyValueRow({
            label: '占用空间',
            valueText: (this.selected() as SnapshotInfo).size + ' · 磁盘 overlay',
            labelColor: Theme.steelInkMuted,
            valueColor: Theme.steelInk,
            compact: true
          })
          Row() {
            Text('一致性')
              .fontSize(10)
              .fontColor(Theme.steelInkMuted)
              .layoutWeight(1)
            Circle({ width: 5, height: 5 })
              .fill(Theme.lime)
            Text((this.selected() as SnapshotInfo).kind === '完整' ? '含内存状态' : '磁盘已冻结')
              .fontSize(10)
              .fontColor(Theme.steelInk)
              .margin({ left: 5 })
          }
          .width('100%')
        }
        .width('100%')
        .margin({ top: 12 })

        Column({ space: 6 }) {
          Text('恢复内容')
            .fontSize(9)
            .fontColor(Theme.steelInkMuted)
            .width('100%')
          Row({ space: 6 }) {
            Row({ space: 5 }) {
              AppIcon({ kind: 'check', iconSize: 10, iconColor: Theme.lime })
              Text('磁盘状态')
                .fontSize(8.5)
                .fontColor(Theme.steelInk)
            }
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(999)
            .backgroundColor('#26FFFFFF')

            if ((this.selected() as SnapshotInfo).kind === '完整') {
              Row({ space: 5 }) {
                AppIcon({ kind: 'check', iconSize: 10, iconColor: Theme.lime })
                Text('内存状态')
                  .fontSize(8.5)
                  .fontColor(Theme.steelInk)
              }
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(999)
              .backgroundColor('#26FFFFFF')
            }
          }
          Text((this.selected() as SnapshotInfo).kind === '完整'
            ? '包含磁盘与 v86 内存状态；恢复后自动运行'
            : '冷快照不保存内存状态；恢复后从恢复的磁盘重新启动')
            .fontSize(8.5)
            .fontColor(Theme.steelInkMuted)
            .width('100%')
        }
        .width('100%')
        .margin({ top: 12 })

        Blank()

        Column({ space: 8 }) {
          PillButton({
            label: '恢复到此快照',
            icon: 'rotate-ccw',
            tone: ButtonTone.PRIMARY,
            onTap: () => {
              this.restoreSnapshot();
            }
          })
            .width('100%')
          Row({ space: 8 }) {
            PillButton({
              label: '副本',
              icon: 'copy',
              tone: ButtonTone.STEEL,
              compact: true,
              onTap: () => {
                this.copySnapshot();
              }
            })
              .layoutWeight(1)
            PillButton({
              label: '删除',
              icon: 'trash-2',
              tone: ButtonTone.STEEL,
              compact: true,
              onTap: () => {
                this.deleteSnapshot();
              }
            })
              .layoutWeight(1)
          }
          .width('100%')
        }
        .width('100%')
      } else {
        Column({ space: 8 }) {
          AppIcon({ kind: 'camera', iconSize: 26, iconColor: Theme.steelInkMuted })
          Text('选择一个快照查看详情')
            .fontSize(13)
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
    .width('100%')
    .height(this.shortScreen ? 330 : 400)
  }

  @Builder
  storageCard() {
    Column() {
      Row() {
        Text('快照存储')
          .fontSize(14)
          .fontColor(Theme.ink)
        Blank()
        Text(this.capacityBytes > 0
          ? Format.formatBytes(this.totalBytes) + ' / ' + Format.formatBytes(this.capacityBytes)
          : Format.formatBytes(this.totalBytes))
          .fontSize(10)
          .fontColor(Theme.muted)
      }
      .width('100%')
      SegmentBar({
        value: this.capacityBytes > 0 ? Math.min(1, this.totalBytes / this.capacityBytes) : 0,
        barHeight: 8
      })
        .margin({ top: 10 })
      Row() {
        Text('冷快照')
          .fontSize(9)
          .fontColor(Theme.muted)
        Blank()
        Text(Format.formatBytes(this.totalBytes))
          .fontSize(9)
          .fontColor(Theme.muted)
      }
      .width('100%')
      .margin({ top: 8 })
      Text(this.items.length === 0
        ? '停止虚拟机后可创建磁盘冷快照'
        : '共 ' + this.items.length.toString() + ' 个快照，完整快照含内存状态')
        .fontSize(9.5)
        .fontColor(Theme.inkSoft)
        .width('100%')
        .margin({ top: 8 })
      Blank()
      Row() {
        Column({ space: 2 }) {
          Text('保留策略')
            .fontSize(9)
            .fontColor(Theme.muted)
          Text('保留最近 5 个')
            .fontSize(10)
            .fontColor(Theme.inkSoft)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        PillButton({
          label: '清理',
          tone: ButtonTone.GHOST,
          compact: true,
          onTap: () => {
            this.cleanup();
          }
        })
      }
      .width('100%')
    }
    .padding({ left: 20, right: 20, top: 16, bottom: 16 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .width('100%')
    .height(this.shortScreen ? 200 : 230)
  }

  @Builder
  compareOverlay() {
    Column() {
      Column({ space: 14 }) {
        Row() {
          Column({ space: 3 }) {
            Text('快照比较')
              .fontSize(20)
              .fontColor(Theme.ink)
            Text('自动比较最近两个快照的元数据')
              .fontSize(11)
              .fontColor(Theme.muted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          CircleButton({
            icon: 'x',
            buttonSize: 32,
            onTap: () => {
              this.compareVisible = false;
            }
          })
        }
        .width('100%')

        Row({ space: 14 }) {
          Column({ space: 5 }) {
            Text('较新')
              .fontSize(9)
              .fontColor(Theme.muted)
            Text(this.compareNewName)
              .fontSize(14)
              .fontColor(Theme.ink)
              .maxLines(2)
            Text(this.compareNewTime)
              .fontSize(10)
              .fontColor(Theme.muted)
            Text(this.compareNewSize)
              .fontSize(11)
              .fontColor(Theme.inkSoft)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .borderRadius(14)
          .backgroundColor('#F7FAFF')

          Column({ space: 5 }) {
            Text('较旧')
              .fontSize(9)
              .fontColor(Theme.muted)
            Text(this.compareOldName)
              .fontSize(14)
              .fontColor(Theme.ink)
              .maxLines(2)
            Text(this.compareOldTime)
              .fontSize(10)
              .fontColor(Theme.muted)
            Text(this.compareOldSize)
              .fontSize(11)
              .fontColor(Theme.inkSoft)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .borderRadius(14)
          .backgroundColor('#F7FAFF')
        }
        .width('100%')

        Column({ space: 4 }) {
          Text(this.compareDeltaTime)
            .fontSize(11)
            .fontColor(Theme.inkSoft)
          Text(this.compareDeltaSize)
            .fontSize(11)
            .fontColor(Theme.inkSoft)
          Text(this.compareKindNote)
            .fontSize(11)
            .fontColor(Theme.inkSoft)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .borderRadius(10)
        .backgroundColor('#F3F6FA')

        Text('当前只比较时间、大小和快照类型，不对 overlay 做逐字节 diff。')
          .fontSize(9)
          .fontColor(Theme.muted)
          .width('100%')
      }
      .width(this.compact ? '92%' : 640)
      .padding(22)
      .borderRadius(24)
      .linearGradient({ angle: 135, colors: Theme.cardGradient() })
      .border({ width: 1, color: Theme.glassBorder })
      .shadow({ radius: 30, color: '#33000000', offsetX: 0, offsetY: 14 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor('#990B1B33')
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: 14 }) {
          Row({ space: 8 }) {
            Column() {
              PageHeader({
                title: '快照',
                titleSuffix: this.vmName,
                subtitle: this.subtitle(),
                compact: this.compact
              })
            }
            .layoutWeight(1)

            this.headerActions()
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row({ space: 12 }) {
            this.statCard(0)
            if (this.wideLayout()) {
              this.statCard(1)
              this.statCard(2)
            }
          }
          .width('100%')

          if (!this.wideLayout()) {
            Column({ space: 12 }) {
              this.timelineCard()
              this.detailCard()
              this.storageCard()
            }
          } else {
            Row({ space: 16 }) {
              this.timelineCard()
              Column({ space: 12 }) {
                this.detailCard()
                this.storageCard()
              }
              .width(380)
            }
            .width('100%')
            .height(600)
            .alignItems(VerticalAlign.Top)
          }

          if (this.statusText.length > 0) {
            Text(this.statusText)
              .fontSize(11)
              .fontColor(Theme.inkSoft)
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

      if (this.compareVisible) {
        this.compareOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
