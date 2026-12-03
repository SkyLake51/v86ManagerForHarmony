import { common } from '@kit.AbilityKit';
import { font, window } from '@kit.ArkUI';
import { AppContext } from '../app/AppContext';
import { Theme } from '../theme/Theme';
import { PageKind, NAV_ITEMS, NavItem } from '../ui/Navigation';
import { WindowMetrics } from '../ui/WindowMetrics';
import { AppIcon } from '../ui/components/Basic';
import { DashboardPage } from '../ui/pages/DashboardPage';
import { VirtualMachinesPage } from '../ui/pages/VirtualMachinesPage';
import { ConsolePage } from '../ui/pages/ConsolePage';
import { SnapshotsPage } from '../ui/pages/SnapshotsPage';
import { SettingsPage } from '../ui/pages/SettingsPage';
import { CreateVmPage } from '../ui/pages/CreateVmPage';

@Entry
@Component
struct Index {
  @State private ready: boolean = false;
  @State private initError: string = '';
  @State private page: PageKind = PageKind.DASHBOARD;
  @State private navToken: number = 0;
  @State private activeId: string = '';
  @State private windowWidth: number = 1280;
  @State private windowHeight: number = 900;
  @State private consoleMounted: boolean = false;
  @State private consoleFullscreen: boolean = false;
  @State private cutoutLeft: number = 0;
  @State private cutoutRight: number = 0;
  @State private cutoutTop: number = 0;
  @State private cutoutBottom: number = 0;

  private syncTimer: number = -1;
  private cutoutTimer: number = -1;

  aboutToAppear(): void {
    try {
      font.registerFont({ familyName: 'lucide', familySrc: $rawfile('fonts/lucide.ttf') });
    } catch (error) {
      // 字体注册失败时图标降级为空字形，不影响功能。
    }
    const context = getContext(this) as common.UIAbilityContext;
    AppContext.init(context).then(() => {
      this.initError = AppContext.initError;
      this.activeId = AppContext.activeId;
      this.ready = true;
    });
    this.syncTimer = setInterval(() => {
      if (AppContext.activeId !== this.activeId) {
        this.activeId = AppContext.activeId;
      }
    }, 800);
    this.scheduleCutoutRefresh();
  }

  aboutToDisappear(): void {
    if (this.syncTimer >= 0) {
      clearInterval(this.syncTimer);
      this.syncTimer = -1;
    }
    if (this.cutoutTimer >= 0) {
      clearTimeout(this.cutoutTimer);
      this.cutoutTimer = -1;
    }
  }

  private scheduleCutoutRefresh(): void {
    if (this.cutoutTimer >= 0) {
      clearTimeout(this.cutoutTimer);
    }
    this.cutoutTimer = setTimeout(() => {
      this.cutoutTimer = -1;
      this.refreshCutoutInsets();
    }, 120);
  }

  private async refreshCutoutInsets(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const win = await window.getLastWindow(context);
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      if (!area.visible) {
        this.cutoutLeft = 0;
        this.cutoutRight = 0;
        this.cutoutTop = 0;
        this.cutoutBottom = 0;
        return;
      }
      const px2vp = (value: number): number => this.getUIContext().px2vp(value);
      const margin = 4;
      this.cutoutLeft = area.leftRect.width > 0 ? Math.ceil(px2vp(area.leftRect.width)) + margin : 0;
      this.cutoutRight = area.rightRect.width > 0 ? Math.ceil(px2vp(area.rightRect.width)) + margin : 0;
      this.cutoutTop = area.topRect.height > 0 ? Math.ceil(px2vp(area.topRect.height)) + margin : 0;
      this.cutoutBottom = area.bottomRect.height > 0 ? Math.ceil(px2vp(area.bottomRect.height)) + margin : 0;
    } catch (error) {
      this.cutoutLeft = 0;
      this.cutoutRight = 0;
      this.cutoutTop = 0;
      this.cutoutBottom = 0;
    }
  }

  private isCompact(): boolean {
    return WindowMetrics.isCompact(this.windowWidth);
  }

  private isLandscape(): boolean {
    return WindowMetrics.isLandscape(this.windowWidth, this.windowHeight);
  }

  private useTopNav(): boolean {
    return WindowMetrics.useTopNav(this.windowWidth);
  }

  private isMedium(): boolean {
    return WindowMetrics.isMedium(this.windowWidth);
  }

private isShortPortrait(): boolean {
    return !this.isLandscape() && this.windowWidth > 0 && this.windowHeight > 0 &&
      this.windowHeight / this.windowWidth < 1.95;
  }

  private sizeClass(): number {
    return WindowMetrics.sizeClass(this.windowWidth);
  }

  private navigate(kind: PageKind): void {
    if (kind === PageKind.CONSOLE) {
      this.consoleMounted = true;
    }
    this.page = kind;
    this.navToken += 1;
  }

  @Builder
  navPill() {
    Row({ space: 2 }) {
      ForEach(NAV_ITEMS, (item: NavItem) => {
        Row() {
          AppIcon({
            kind: item.icon,
            iconSize: 15,
            iconColor: this.page === item.kind ? Theme.white : Theme.onDarkMuted
          })
        }
        .padding({ left: 11, right: 11, top: 9, bottom: 9 })
        .borderRadius(999)
        .backgroundColor(this.page === item.kind ? Theme.accent : Color.Transparent)
        .onClick(() => this.navigate(item.kind))
      }, (item: NavItem) => item.label)
    }
    .padding(6)
    .borderRadius(999)
    .backgroundColor(Theme.charcoal)
    .shadow({ radius: 18, color: '#1A0E1A30', offsetX: 0, offsetY: 8 })
  }

  @Builder
  addButton() {
    Stack() {
      AppIcon({ kind: 'plus', iconSize: 18, iconColor: Theme.white })
    }
    .width(38)
    .height(38)
    .borderRadius(19)
    .backgroundColor(Theme.accent)
    .onClick(() => this.navigate(PageKind.CREATE_VM))
  }

  @Builder
  bottomNav() {
    Row() {
      ForEach(NAV_ITEMS, (item: NavItem) => {
        Column({ space: 3 }) {
          AppIcon({
            kind: item.icon,
            iconSize: 19,
            iconColor: this.page === item.kind ? Theme.accent : Theme.muted
          })
          Text(item.label)
            .fontSize(9.5)
            .fontColor(this.page === item.kind ? Theme.accentDeep : Theme.muted)
        }
        .layoutWeight(1)
        .height(54)
        .justifyContent(FlexAlign.Center)
        .onClick(() => this.navigate(item.kind))
      }, (item: NavItem) => item.label)
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
    .backgroundColor('#F2FFFFFF')
    .border({ width: 1, color: Theme.glassBorder })
    .borderRadius(999)
    .shadow({ radius: 18, color: '#1A0E1A30', offsetX: 0, offsetY: 8 })
  }

  @Builder
  topBar() {
    Row() {
      Row({ space: 10 }) {
        Image($rawfile('app_logo.png'))
          .width(32)
          .height(32)
          .objectFit(ImageFit.Contain)
        Text('v86 manager')
          .fontSize(this.isCompact() ? 16 : 18)
          .fontColor(Theme.ink)
          .letterSpacing(-0.5)
      }
      .alignItems(VerticalAlign.Center)
      .layoutWeight(1)

      if (this.useTopNav()) {
        this.navPill()
      }

      Row({ space: 8 }) {
        this.addButton()
      }
      .layoutWeight(1)
      .justifyContent(FlexAlign.End)
    }
    .width('100%')
    .height((this.isCompact() ? 56 : 64) + this.cutoutTop)
    .padding({
      left: (this.isCompact() ? 14 : 24) + this.cutoutLeft,
      right: (this.isCompact() ? 14 : 24) + this.cutoutRight,
      top: this.cutoutTop
    })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  pageHost() {
    Stack() {
      DashboardPage({
        shortScreen: this.isShortPortrait(),
        navToken: this.navToken,
        activeId: this.activeId,
        compact: this.isCompact(),
        sizeClass: this.sizeClass(),
        onNavigate: (kind: PageKind) => this.navigate(kind)
      })
        .visibility(this.page === PageKind.DASHBOARD ? Visibility.Visible : Visibility.None)

      VirtualMachinesPage({
        shortScreen: this.isShortPortrait(),
        navToken: this.navToken,
        activeId: this.activeId,
        compact: this.isCompact(),
        sizeClass: this.sizeClass(),
        onNavigate: (kind: PageKind) => this.navigate(kind)
      })
        .visibility(this.page === PageKind.VIRTUAL_MACHINES ? Visibility.Visible : Visibility.None)

      if (this.consoleMounted) {
        ConsolePage({
          shortScreen: this.isShortPortrait(),
          navToken: this.navToken,
          activeId: this.activeId,
          compact: this.isCompact(),
          landscape: this.isLandscape(),
          windowHeight: this.windowHeight,
          consoleVisible: this.page === PageKind.CONSOLE,
          fullscreen: this.consoleFullscreen,
          onFullscreenChange: (value: boolean) => {
            this.consoleFullscreen = value;
          },
          onNavigate: (kind: PageKind) => this.navigate(kind)
        })
          .visibility(this.page === PageKind.CONSOLE ? Visibility.Visible : Visibility.None)
      }

      SnapshotsPage({
        shortScreen: this.isShortPortrait(),
        navToken: this.navToken,
        activeId: this.activeId,
        compact: this.isCompact(),
        sizeClass: this.sizeClass(),
        onNavigate: (kind: PageKind) => this.navigate(kind)
      })
        .visibility(this.page === PageKind.SNAPSHOTS ? Visibility.Visible : Visibility.None)

      SettingsPage({
        shortScreen: this.isShortPortrait(),
        navToken: this.navToken,
        compact: this.isCompact(),
        sizeClass: this.sizeClass(),
        onNavigate: (kind: PageKind) => this.navigate(kind)
      })
        .visibility(this.page === PageKind.SETTINGS ? Visibility.Visible : Visibility.None)

      CreateVmPage({
        shortScreen: this.isShortPortrait(),
        navToken: this.navToken,
        compact: this.isCompact(),
        sizeClass: this.sizeClass(),
        onNavigate: (kind: PageKind) => this.navigate(kind)
      })
        .visibility(this.page === PageKind.CREATE_VM ? Visibility.Visible : Visibility.None)
    }
    .width('100%')
    .layoutWeight(1)
    .padding({
      left: (this.consoleFullscreen ? 0 : (this.isCompact() ? 14 : 24)) + this.cutoutLeft,
      right: (this.consoleFullscreen ? 0 : (this.isCompact() ? 14 : 24)) + this.cutoutRight
    })
    .clip(true)
  }

  @Builder
  loadingView() {
    Column({ space: 12 }) {
      Image($rawfile('app_logo.png'))
        .width(64)
        .height(64)
        .objectFit(ImageFit.Contain)
      Text('v86 manager')
        .fontSize(22)
        .fontColor(Theme.ink)
      Text('正在准备虚拟机数据…')
        .fontSize(12)
        .fontColor(Theme.muted)
      LoadingProgress()
        .width(28)
        .height(28)
        .color(Theme.accent)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  errorView() {
    Column({ space: 10 }) {
      AppIcon({ kind: 'triangle-alert', iconSize: 26, iconColor: Theme.danger })
      Text('初始化失败')
        .fontSize(18)
        .fontColor(Theme.ink)
      Text(this.initError)
        .fontSize(12)
        .fontColor(Theme.muted)
        .maxLines(6)
      Text('请重启应用；若持续失败，请通过 hdc hilog 查看 V86Manager 日志。')
        .fontSize(11)
        .fontColor(Theme.muted)
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Column() {
      if (!this.ready) {
        this.loadingView()
      } else if (this.initError.length > 0) {
        this.errorView()
      } else {
        if (!this.consoleFullscreen) {
          this.topBar()
        }
        this.pageHost()
        if (!this.consoleFullscreen && !this.useTopNav()) {
          Column() {
            this.bottomNav()
          }
          .width('100%')
          .padding({
            left: 10 + this.cutoutLeft,
            right: 10 + this.cutoutRight,
            bottom: 8 + this.cutoutBottom
          })
        }
      }
    }
    .width('100%')
    .height('100%')
    .linearGradient({ angle: 135, colors: Theme.pageGradient() })
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width = Number(newValue.width);
      const height = Number(newValue.height);
      if (width > 0) {
        this.windowWidth = width;
      }
      if (height > 0) {
        this.windowHeight = height;
      }
      this.scheduleCutoutRefresh();
    })
  }
}
