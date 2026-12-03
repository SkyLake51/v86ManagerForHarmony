import { promptAction, window } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { AppContext } from '../../app/AppContext';
import { VmSessionState } from '../../domain/Models';
import { Theme } from '../../theme/Theme';
import { Format } from '../../util/Format';
import { Log } from '../../util/Log';
import { PageKind } from '../Navigation';
import {
  AppIcon,
  ButtonTone,
  CircleButton,
  PageHeader,
  PillButton,
  SegmentBar,
  Sparkline
} from '../components/Basic';

@Component
export struct ConsolePage {
  @Prop @Watch('onActiveChanged') activeId: string = '';
  @Prop @Watch('onNavTokenChanged') navToken: number = 0;
  @Prop @Watch('onConsoleVisibleChanged') consoleVisible: boolean = false;
  @Prop compact: boolean = false;
  @Prop landscape: boolean = false;
  @Prop windowHeight: number = 900;
  @Prop shortScreen: boolean = false;
  @Prop fullscreen: boolean = false;
  onFullscreenChange: (value: boolean) => void = () => {
  };
  onNavigate: (kind: PageKind) => void = () => {
  };

  @State private url: string = '';
  @State private webLoaded: boolean = false;
  @State private stateText: string = '已停止';
  @State private stateColor: string = Theme.stopped;
  @State private vmName: string = '';
  @State private uptimeText: string = '00:00:00';
  @State private fpsText: string = '—';
  @State private cpuText: string = '—';
  @State private memoryText: string = '—';
  @State private diskText: string = '—';
  @State private cpuValues: string = '';
  @State private memoryRatio: number = 0;
  @State private diskRatio: number = 0;
  @State private serialText: string = '等待串口/运行时输出…';
  @State private snapshotStatus: string = '停止状态可创建快照';
  @State private canStart: boolean = true;
  @State private canStop: boolean = false;
  @State private keyboardOn: boolean = false;
  @State private imeText: string = '';
  @State private screenWidth: number = 0;
  @State private ctrlOn: boolean = false;
  @State private altOn: boolean = false;
  @State private rendererNotice: string = '';

  private controller: webview.WebviewController = new webview.WebviewController();
  private imeGuestSent: string = '';
  private imeSuppress: boolean = false;
  private timerId: number = -1;
  private cpuHistory: Array<number> = [];
  private lastDiskRead: number = 0;
  private lastDiskWrite: number = 0;
  private lastSampleAt: number = 0;
  private builtGeneration: number = -1;
  private builtSessionId: string = '';
  private keepScreenOnApplied: boolean = false;
  private rendererRecoveryAttempts: number = 0;

  aboutToAppear(): void {
    this.ensureUrl();
    this.timerId = setInterval(() => {
      this.tick();
    }, 1000);
    this.tick();
    this.updateKeepScreenOn();
  }

  aboutToDisappear(): void {
    if (this.fullscreen) {
      this.restoreWindowMode();
    }
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    this.setKeepScreenOn(false);
  }

  onActiveChanged(): void {
    this.rendererRecoveryAttempts = 0;
    this.rendererNotice = '';
    if (this.keyboardOn) {
      this.hideKeyboard();
    }
    this.builtGeneration = -1;
    this.cpuHistory = [];
    this.cpuValues = '';
    this.serialText = '等待串口/运行时输出…';
    this.ensureUrl();
    this.tick();
    this.updateKeepScreenOn();
  }

  onNavTokenChanged(): void {
    this.ensureUrl();
    this.updateKeepScreenOn();
  }

  onConsoleVisibleChanged(): void {
    if (!this.consoleVisible && this.keyboardOn) {
      this.hideKeyboard();
    }
    this.updateKeepScreenOn();
  }

  private updateKeepScreenOn(): void {
    this.setKeepScreenOn(this.consoleVisible && this.activeId.length > 0 && this.url.length > 0);
  }

  private setKeepScreenOn(enabled: boolean): void {
    if (enabled === this.keepScreenOnApplied) {
      return;
    }
    this.keepScreenOnApplied = enabled;
    this.setKeepScreenOnAsync(enabled).catch((error: Object) => {
      Log.exception('设置屏幕常亮失败', error);
    });
  }

  private async setKeepScreenOnAsync(enabled: boolean): Promise<void> {
    const win = await window.getLastWindow(getContext(this));
    await win.setWindowKeepScreenOn(enabled);
  }

  private renderExitReasonText(reason: number): string {
    if (reason === 1) {
      return 'SIGKILL/被终止';
    }
    if (reason === 2) {
      return '渲染进程崩溃';
    }
    if (reason === 3) {
      return '内存不足 OOM';
    }
    if (reason === 4) {
      return '未知原因';
    }
    return '渲染进程异常终止';
  }

  private handleRenderExited(reason: number): void {
    const reasonText = this.renderExitReasonText(reason);
    Log.warn('ArkWeb 渲染进程退出：' + reasonText + '，reason=' + reason.toString());
    this.webLoaded = false;
    this.rendererNotice = '渲染进程退出：' + reasonText;
    if (!this.consoleVisible || this.url.length === 0) {
      return;
    }
    if (this.rendererRecoveryAttempts >= 2) {
      promptAction.showToast({ message: '控制台渲染进程多次退出，请停止后重新启动虚拟机' });
      return;
    }
    this.rendererRecoveryAttempts += 1;
    promptAction.showToast({ message: '控制台渲染进程退出，正在恢复…' });
    setTimeout(() => {
      if (this.url.length === 0 || !this.consoleVisible) {
        return;
      }
      this.controller.loadUrl(this.url);
    }, 800);
  }

  private ensureUrl(): void {
    const id = AppContext.activeId;
    if (id.length === 0) {
      this.url = '';
      this.builtSessionId = '';
      this.builtGeneration = -1;
      return;
    }
    const runtime = AppContext.sessions.findRuntime(id);
    if (runtime === null) {
      this.url = '';
      return;
    }
    const generation = runtime.session.createdAt;
    if (generation !== this.builtGeneration || this.builtSessionId !== id || this.url.length === 0) {
      const url = AppContext.runtimeUrl(id);
      if (url.length > 0) {
        this.builtGeneration = generation;
        this.builtSessionId = id;
        this.url = url;
        this.webLoaded = false;
        this.cpuHistory = [];
        this.cpuValues = '';
        this.serialText = '等待串口/运行时输出…';
      }
    }
  }

  private tick(): void {
    this.ensureUrl();
    const session = AppContext.sessions.find(AppContext.activeId);
    if (session === null) {
      this.stateText = '已停止';
      this.stateColor = Theme.stopped;
      this.uptimeText = '00:00:00';
      this.fpsText = '—';
      this.cpuText = '—';
      this.memoryText = '—';
      this.diskText = '—';
      this.canStart = true;
      this.canStop = false;
      this.vmName = '';
      return;
    }
    this.vmName = session.name;
    this.stateText = this.stateLabel(session.state);
    this.stateColor = this.stateColorOf(session.state);
    this.uptimeText = Format.uptime(session.uptimeSeconds());
    this.canStart = session.state === VmSessionState.STOPPED || session.state === VmSessionState.ERROR;
    this.canStop = session.state === VmSessionState.RUNNING;
    const metrics = AppContext.sessions.metrics(session.id);
    if (metrics !== null) {
      this.fpsText = Math.round(metrics.fps).toString() + ' FPS';
      this.cpuText = metrics.cpuPercent.toFixed(1) + '%';
      this.memoryText = Math.round(metrics.configuredMemoryBytes / 1024 / 1024).toString() + ' MB · 宿主 ' +
        Math.round(metrics.workingSetBytes / 1024 / 1024).toString() + ' MB';
      const now = Date.now();
      const elapsed = Math.max(0.001, (now - this.lastSampleAt) / 1000);
      const readRate = this.lastSampleAt === 0 ? 0 :
        Math.max(0, (metrics.diskReadBytes - this.lastDiskRead) / elapsed);
      const writeRate = this.lastSampleAt === 0 ? 0 :
        Math.max(0, (metrics.diskWriteBytes - this.lastDiskWrite) / elapsed);
      this.lastDiskRead = metrics.diskReadBytes;
      this.lastDiskWrite = metrics.diskWriteBytes;
      this.lastSampleAt = now;
      this.diskText = 'R ' + Format.rate(readRate) + ' · W ' + Format.rate(writeRate);
      this.memoryRatio = Math.max(0, Math.min(1, metrics.workingSetBytes / (1024 * 1024 * 1024)));
      this.diskRatio = Math.max(0, Math.min(1, (readRate + writeRate) / (10 * 1024 * 1024)));
      if (session.state === VmSessionState.RUNNING) {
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
      }
    }
    const serial = session.serialLog;
    if (serial.length > 0) {
      this.serialText = serial.length > 6000 ? serial.substring(serial.length - 6000) : serial;
    }
  }

  private stateLabel(state: VmSessionState): string {
    if (state === VmSessionState.STARTING) {
      return '启动中…';
    }
    if (state === VmSessionState.RUNNING) {
      return '运行中';
    }
    if (state === VmSessionState.STOPPING) {
      return '停止中…';
    }
    if (state === VmSessionState.PAUSED) {
      return '已暂停';
    }
    if (state === VmSessionState.ERROR) {
      return '错误';
    }
    return '已停止';
  }

  private stateColorOf(state: VmSessionState): string {
    if (state === VmSessionState.RUNNING) {
      return Theme.lime;
    }
    if (state === VmSessionState.ERROR) {
      return Theme.danger;
    }
    return Theme.stopped;
  }

  private runScript(script: string): void {
    if (!this.webLoaded) {
      promptAction.showToast({ message: '控制台还在加载，请稍候' });
      return;
    }
    try {
      this.controller.runJavaScript(script).catch((error: Object) => {
        Log.exception('runJavaScript 失败', error);
      });
    } catch (error) {
      // controller 尚未附着到 Web 时 runJavaScript 可能同步抛错。
      Log.exception('runJavaScript 同步失败', error as Object);
      promptAction.showToast({ message: '控制台尚未就绪，请稍后重试' });
    }
  }

  private start(): void {
    const session = AppContext.sessions.find(AppContext.activeId);
    if (session === null) {
      return;
    }
    AppContext.sessions.stopOthers(session.id);
    AppContext.sessions.setState(session.id, VmSessionState.STARTING);
    this.stateText = '启动中…';
    this.canStart = false;
    this.canStop = false;
    this.runScript('window.startV86 && window.startV86();');
  }

  private powerOff(): void {
    this.runScript('window.powerOffV86 && window.powerOffV86();');
  }

  private restart(): void {
    this.runScript('window.restartV86 && window.restartV86();');
  }

  // ---- 软键盘 + 专用键栏 ------------------------------------------------

  private showKeyboard(): void {
    this.keyboardOn = true;
    this.resetIme();
    this.imeSuppress = false;
    const focusIme = (): void => {
      try {
        focusControl.requestFocus('console-ime');
      } catch (error) {
        Log.exception('聚焦软键盘失败', error as Object);
      }
    };
    // 首次渲染/输入法服务就绪有延迟，重试几次保证键盘能拉起。
    setTimeout(focusIme, 120);
    setTimeout(focusIme, 400);
    setTimeout(focusIme, 800);
  }

  private hideKeyboard(): void {
    this.keyboardOn = false;
    this.resetIme();
    this.releaseModifiers();
    setTimeout(() => {
      try {
        focusControl.requestFocus('console-web');
      } catch (error) {
        // Web 不可聚焦时忽略。
      }
    }, 80);
  }

  private toggleKeyboard(): void {
    if (this.keyboardOn) {
      this.hideKeyboard();
    } else {
      this.showKeyboard();
    }
  }

  private enterFullscreen(): void {
    if (this.fullscreen) {
      return;
    }
    this.onFullscreenChange(true);
    this.applyLandscapeFullscreen().catch((error: Object) => {
      Log.exception('进入全屏失败', error);
    });
  }

  private exitFullscreen(): void {
    if (!this.fullscreen) {
      return;
    }
    this.onFullscreenChange(false);
    this.restoreWindowMode();
  }

  private orientationLocked: boolean = false;

  private async applyLandscapeFullscreen(): Promise<void> {
    try {
      const win = await window.getLastWindow(getContext(this));
      // 已经是横屏时不再强制方向，避免整屏被额外旋转 180°。
      if (!this.landscape) {
        await win.setPreferredOrientation(window.Orientation.AUTO_ROTATION_LANDSCAPE);
        this.orientationLocked = true;
      }
      // 全屏只隐藏应用内导航，不隐藏系统状态栏/导航栏。
      await win.setWindowSystemBarEnable(['status', 'navigation']);
      await win.setWindowLayoutFullScreen(false);
    } catch (error) {
      Log.exception('设置横屏全屏窗口失败', error as Object);
    }
  }

  private restoreWindowMode(): void {
    this.restoreWindowModeAsync().catch((error: Object) => {
      Log.exception('退出全屏恢复窗口失败', error);
    });
  }

  private async restoreWindowModeAsync(): Promise<void> {
    try {
      if (this.orientationLocked) {
        const win = await window.getLastWindow(getContext(this));
        await win.setPreferredOrientation(window.Orientation.AUTO_ROTATION);
        this.orientationLocked = false;
      }
    } catch (error) {
      Log.exception('恢复窗口模式失败', error as Object);
    }
  }

  private resetIme(): void {
    this.imeSuppress = true;
    this.imeText = '';
    this.imeGuestSent = '';
  }

  /** value 是已提交文本；previewText 是 IME 组合中的预览文本，两者都要同步到 guest。 */
  private onImeChange(value: string, previewText?: PreviewText): void {
    if (this.imeSuppress) {
      this.imeSuppress = false;
      return;
    }
    const preview = previewText === undefined ? '' : previewText.value;
    const target = (value + preview).replace(/[^\x20-\x7E]/g, '');
    this.syncImeToGuest(target);
  }

  private syncImeToGuest(target: string): void {
    const sent = this.imeGuestSent;
    if (target.startsWith(sent)) {
      const added = target.substring(sent.length);
      if (added.length > 0) {
        this.sendTextDirect(added);
      }
    } else if (sent.startsWith(target)) {
      this.sendBackspaces(sent.length - target.length);
    } else {
      this.sendBackspaces(sent.length);
      if (target.length > 0) {
        this.sendTextDirect(target);
      }
    }
    this.imeGuestSent = target;
  }

  private sendTextDirect(text: string): void {
    const ascii = text.replace(/[^\x20-\x7E]/g, '');
    if (ascii.length === 0) {
      return;
    }
    this.runScript('window.v86TypeText && window.v86TypeText(' + JSON.stringify(ascii) + ');');
  }

  private sendBackspaces(count: number): void {
    const safe = Math.min(Math.max(0, count), 32);
    for (let i = 0; i < safe; i++) {
      this.sendKey('backspace');
    }
  }

  private sendSpecialKey(name: string): void {
    this.sendKey(name);
    if (name === 'enter') {
      this.resetIme();
    } else if (name === 'backspace' && this.imeGuestSent.length > 0) {
      this.imeGuestSent = this.imeGuestSent.substring(0, this.imeGuestSent.length - 1);
    }
  }

  private sendKey(name: string): void {
    this.runScript("window.v86Key && window.v86Key('" + name + "');");
  }

  private toggleModifier(name: string): void {
    const isCtrl = name === 'ctrl';
    if (isCtrl) {
      this.ctrlOn = !this.ctrlOn;
    } else {
      this.altOn = !this.altOn;
    }
    const down = isCtrl ? this.ctrlOn : this.altOn;
    this.runScript("window.v86Modifier && window.v86Modifier('" + name + "', " +
      (down ? 'true' : 'false') + ');');
  }

  private releaseModifiers(): void {
    this.ctrlOn = false;
    this.altOn = false;
    if (this.webLoaded) {
      this.runScript('window.v86ReleaseModifiers && window.v86ReleaseModifiers();');
    }
  }

  private modifierActive(name: string): boolean {
    return name === 'ctrl' ? this.ctrlOn : name === 'alt' ? this.altOn : false;
  }

  private async createSnapshot(): Promise<void> {
    const session = AppContext.sessions.find(AppContext.activeId);
    if (session === null) {
      this.snapshotStatus = '请先选择一台虚拟机。';
      return;
    }
    if (session.state !== VmSessionState.STOPPED) {
      this.snapshotStatus = '请先停止虚拟机，再创建快照。';
      return;
    }
    try {
      const record = await AppContext.requireRepository().get(session.id);
      if (record === null) {
        this.snapshotStatus = '虚拟机记录不存在。';
        return;
      }
      await AppContext.requireSnapshots().create(record, session, '控制台快照 ' + Format.dateTime(Date.now()));
      this.snapshotStatus = '快照已创建。';
    } catch (error) {
      this.snapshotStatus = '创建失败：' + AppContext.messageOf(error as Object);
    }
  }

  private async deleteLatestSnapshot(): Promise<void> {
    const session = AppContext.sessions.find(AppContext.activeId);
    if (session === null) {
      this.snapshotStatus = '请先选择一台虚拟机。';
      return;
    }
    const snapshots = await AppContext.requireRepository().listSnapshots(session.id);
    if (snapshots.length === 0) {
      this.snapshotStatus = '没有可删除的快照。';
      return;
    }
    await AppContext.requireSnapshots().delete(snapshots[0]);
    this.snapshotStatus = '最近快照已删除。';
  }

  @Builder
  headerActions() {
    Row({ space: 8 }) {
      CircleButton({
        icon: 'play',
        buttonSize: 38,
        iconColor: this.canStart ? Theme.ink : Theme.muted,
        active: this.canStart,
        onTap: () => this.start()
      })
      CircleButton({
        icon: 'square',
        buttonSize: 38,
        iconColor: this.canStop ? Theme.ink : Theme.muted,
        active: this.canStop,
        onTap: () => this.powerOff()
      })
      CircleButton({
        icon: 'rotate-cw',
        buttonSize: 38,
        iconColor: this.canStop ? Theme.ink : Theme.muted,
        active: this.canStop,
        onTap: () => this.restart()
      })
      CircleButton({
        icon: 'maximize-2',
        buttonSize: 38,
        iconColor: Theme.ink,
        onTap: () => this.enterFullscreen()
      })
      CircleButton({
        icon: 'keyboard',
        buttonSize: 38,
        iconColor: this.keyboardOn ? Theme.accentDeep : Theme.ink,
        onTap: () => this.toggleKeyboard()
      })
    }
  }

  @Builder
  keyCap(label: string, name: string) {
    Text(label)
      .fontSize(11)
      .fontColor(this.modifierActive(name) ? Theme.accentDeep : Theme.onDark)
      .backgroundColor(this.modifierActive(name) ? Theme.accentSoft : '#1E3550')
      .padding({ left: 11, right: 11, top: 6, bottom: 6 })
      .borderRadius(8)
      .onClick(() => {
        if (name === 'ctrl' || name === 'alt') {
          this.toggleModifier(name);
        } else {
          this.sendSpecialKey(name);
        }
      })
  }

  @Builder
  keyBar() {
    Scroll() {
      Row({ space: 6 }) {
        this.keyCap('Esc', 'esc')
        this.keyCap('Tab', 'tab')
        this.keyCap('Ctrl', 'ctrl')
        this.keyCap('Alt', 'alt')
        this.keyCap('←', 'left')
        this.keyCap('↑', 'up')
        this.keyCap('↓', 'down')
        this.keyCap('→', 'right')
        this.keyCap('Enter', 'enter')
        this.keyCap('⌫', 'backspace')
        this.keyCap('Del', 'del')
        this.keyCap('F1', 'f1')
        this.keyCap('F2', 'f2')
        this.keyCap('F3', 'f3')
        this.keyCap('F4', 'f4')
        this.keyCap('F5', 'f5')
        this.keyCap('F6', 'f6')
        this.keyCap('F7', 'f7')
        this.keyCap('F8', 'f8')
        this.keyCap('F9', 'f9')
        this.keyCap('F10', 'f10')
        this.keyCap('F11', 'f11')
        this.keyCap('F12', 'f12')
      }
      .padding({ left: 2, right: 2 })
    }
    .width('100%')
    .height(38)
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .margin({ top: 8 })
  }

  /** 竖屏下控制台按 4:3 屏幕比例给高度，避免 Scroll 里 layoutWeight 把画面压扁。 */
  private compactScreenHeight(): number {
    const width = this.screenWidth > 0 ? this.screenWidth : 360;
    const ratio = this.shortScreen ? 0.62 : 0.75;
    const padding = this.shortScreen ? 28 : 40;
    return Math.max(220, Math.min(520, Math.round(width * ratio) + padding));
  }

  /** 横屏时屏幕高度同时受可用窗口高度和 4:3 宽度约束。 */
  private landscapeScreenHeight(): number {
    const width = this.screenWidth > 0 ? this.screenWidth : 360;
    const ratioHeight = Math.round(width * 0.75) + 40;
    const available = Math.max(220, this.windowHeight - 210);
    return Math.min(620, Math.min(ratioHeight, available));
  }

  private screenHeight(): number {
    return this.landscape ? this.landscapeScreenHeight() : this.compactScreenHeight();
  }

  @Builder
  screenPanel() {
    Column() {
      Stack() {
        if (this.url.length > 0) {
          Web({ src: this.url, controller: this.controller })
            .id('console-web')
            .width('100%')
            .height('100%')
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .fileAccess(true)
            .zoomAccess(false)
            .mixedMode(MixedMode.All)
            .onPageEnd(() => {
              this.webLoaded = true;
            })
            .onRenderExited((event: OnRenderExitedEvent) => {
              if (event) {
                this.handleRenderExited(event.renderExitReason);
              }
            })
            .onErrorReceive((event: OnErrorReceiveEvent) => {
              // 子资源 404 不应让「启动」按钮失效；只看主文档。
              if (event.request.isMainFrame()) {
                this.webLoaded = false;
              }
            })
        } else {
          Column({ space: 8 }) {
            AppIcon({ kind: 'monitor-pause', iconSize: 30, iconColor: Theme.onDarkFaint })
            Text('还没有可用的虚拟机')
              .fontSize(13)
              .fontColor(Theme.onDarkMuted)
            Text('先在「虚拟机」页面选择一台虚拟机')
              .fontSize(10)
              .fontColor(Theme.onDarkFaint)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }
        // 不可见的 IME 宿主：系统软键盘输入直接转给 guest；不显示输入条。
        if (this.keyboardOn) {
          TextInput({ text: $$this.imeText })
            .id('console-ime')
            .type(InputType.Normal)
            .enableAutoFill(false)
            .width(2)
            .height(2)
            .opacity(0.01)
            .position({ x: 0, y: 0 })
            .backgroundColor(Color.Transparent)
            .fontColor(Color.Transparent)
            .caretColor(Color.Transparent)
            .onChange((value: string, previewText?: PreviewText) => {
              this.onImeChange(value, previewText);
            })
            .onSubmit(() => {
              this.sendKey('enter');
              this.resetIme();
            })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .borderRadius(18)
      .backgroundColor(Theme.terminalBg)
      .border({ width: 1, color: '#1FFFFFFF' })
      .clip(true)

      if (!this.fullscreen) {
        Row({ space: 10 }) {
          Row({ space: 6 }) {
            Circle({ width: 6, height: 6 })
              .fill(this.stateColor)
            Text(this.stateText)
              .fontSize(11)
              .fontColor(Theme.onDark)
          }
          .alignItems(VerticalAlign.Center)
          Text('|')
            .fontSize(11)
            .fontColor('#213A57')
          Text(this.uptimeText)
            .fontSize(11)
            .fontColor(Theme.onDarkMuted)
          Text(this.fpsText)
            .fontSize(10)
            .fontColor(Theme.onDarkFaint)
          Blank()
          Text(this.vmName)
            .fontSize(10)
            .fontColor(Theme.onDarkMuted)
            .maxLines(1)
        }
        .width('100%')
        .height(34)
        .alignItems(VerticalAlign.Center)
      }
    }
    .padding(this.fullscreen ? 0 : 14)
    .borderRadius(this.fullscreen ? 0 : 28)
    .backgroundColor(Theme.charcoal)
    .shadow(this.fullscreen
      ? { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 }
      : { radius: 26, color: '#24101828', offsetX: 0, offsetY: 12 })
    .width('100%')
    .height(this.fullscreen ? '100%' : (this.screenHeight().toString() + 'vp'))
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width = Number(newValue.width);
      if (width > 0 && Math.abs(width - this.screenWidth) > 1) {
        this.screenWidth = width;
      }
    })
  }

  @Builder
  performanceCard() {
    Column() {
      Row() {
        Text('实时性能')
          .fontSize(14)
          .fontColor(Theme.ink)
        Blank()
        Text('实时')
          .fontSize(9)
          .fontColor('#7FB2FF')
          .backgroundColor(Theme.accentSoft)
          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
          .borderRadius(999)
      }
      .width('100%')

      Row() {
        Text('CPU 使用率')
          .fontSize(10)
          .fontColor(Theme.muted)
        Blank()
        Text(this.cpuText)
          .fontSize(11)
          .fontColor(Theme.ink)
      }
      .width('100%')
      .margin({ top: 8 })

      Sparkline({ values: this.cpuValues, chartHeight: 54, strokeWidth: 2 })
        .margin({ top: 4 })

      Column({ space: 4 }) {
        Row() {
          Text('内存')
            .fontSize(10)
            .fontColor(Theme.muted)
          Blank()
          Text(this.memoryText)
            .fontSize(10)
            .fontColor(Theme.ink)
            .maxLines(1)
        }
        .width('100%')
        SegmentBar({ value: this.memoryRatio, barHeight: 5, segmentWidth: 4, gapSize: 3 })
      }
      .width('100%')
      .margin({ top: 8 })

      Column({ space: 4 }) {
        Row() {
          Text('磁盘 I/O')
            .fontSize(10)
            .fontColor(Theme.muted)
          Blank()
          Text(this.diskText)
            .fontSize(10)
            .fontColor(Theme.ink)
            .maxLines(1)
        }
        .width('100%')
        SegmentBar({ value: this.diskRatio, barHeight: 5, segmentWidth: 4, gapSize: 3 })
      }
      .width('100%')
      .margin({ top: 8 })
    }
    .padding({ left: 18, right: 18, top: 14, bottom: 14 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .width('100%')
    .height(this.compact ? 188 : 252)
  }

  @Builder
  serialCard() {
    Column() {
      Row() {
        Text('串口 / 运行时')
          .fontSize(13)
          .fontColor(Theme.onDark)
        Blank()
        CircleButton({
          icon: 'trash-2',
          buttonSize: 26,
          dark: true,
          iconColor: Theme.onDarkMuted,
          onTap: () => {
            const session = AppContext.sessions.find(AppContext.activeId);
            if (session !== null) {
              session.serialLog = '';
              this.serialText = '等待串口/运行时输出…';
            }
          }
        })
      }
      .width('100%')

      Scroll() {
        Text(this.serialText)
          .fontSize(9.5)
          .fontColor(Theme.terminalInk)
          .padding({ top: 8 })
          .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .margin({ top: 6 })
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .borderRadius(24)
    .backgroundColor(Theme.charcoal)
    .width('100%')
    .height(this.compact ? 170 : 230)
  }

  @Builder
  snapshotCard() {
    Column() {
      Text('快照')
        .fontSize(13)
        .fontColor(Theme.ink)
        .width('100%')
      PillButton({
        label: '创建快照',
        icon: 'camera',
        tone: ButtonTone.PRIMARY,
        onTap: () => {
          this.createSnapshot();
        }
      })
        .width('100%')
        .margin({ top: 10 })
      PillButton({
        label: '删除最近快照',
        icon: 'trash-2',
        tone: ButtonTone.GHOST,
        onTap: () => {
          this.deleteLatestSnapshot();
        }
      })
        .width('100%')
        .margin({ top: 8 })
      Text(this.snapshotStatus)
        .fontSize(10)
        .fontColor(Theme.muted)
        .width('100%')
        .margin({ top: 8 })
    }
    .padding(16)
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .width('100%')
    .height(this.compact ? 158 : 180)
  }

  @Builder
  fullscreenControls() {
    Row({ space: 10 }) {
      CircleButton({
        icon: 'minimize-2',
        buttonSize: 44,
        dark: true,
        iconColor: Theme.white,
        onTap: () => this.exitFullscreen()
      })
      CircleButton({
        icon: 'keyboard',
        buttonSize: 44,
        dark: true,
        iconColor: this.keyboardOn ? Theme.accent : Theme.white,
        onTap: () => this.toggleKeyboard()
      })
    }
    .padding(7)
    .borderRadius(999)
    .backgroundColor('#40000000')
    .margin({ top: 16, right: 16 })
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Scroll() {
        Column({ space: 14 }) {
          if (!this.fullscreen) {
            Row({ space: 8 }) {
              Column() {
                PageHeader({
                  title: '控制台',
                  titleSuffix: (!this.compact && this.canStop) ? this.vmName : '',
                  subtitle: (this.compact && this.canStop) ? this.vmName : '',
                  compact: this.compact
                })
              }
              .layoutWeight(1)

              this.headerActions()
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }

          if (this.keyboardOn && !this.fullscreen) {
            this.keyBar()
          }

          Flex({
            direction: (this.landscape && !this.fullscreen) ? FlexDirection.Row : FlexDirection.Column,
            alignItems: this.landscape ? ItemAlign.Start : ItemAlign.Stretch,
            justifyContent: FlexAlign.Start
          }) {
            Column() {
              this.screenPanel()
            }
            .width('100%')
            .height(this.fullscreen ? '100%' : 'auto')
            .layoutWeight((this.landscape && !this.fullscreen) ? 1 : 0)
            .margin({ right: (this.landscape && !this.fullscreen) ? 16 : 0 })

            if (!this.fullscreen) {
              Column({ space: 12 }) {
                this.performanceCard()
                this.serialCard()
                this.snapshotCard()
              }
              .width(this.landscape ? (this.compact ? 280 : 330) : '100%')
              .margin({ top: this.landscape ? 0 : 12 })
            }
          }
          .width('100%')
          .height(this.fullscreen ? '100%' : 'auto')
        }
        .width('100%')
        .height(this.fullscreen ? '100%' : 'auto')
        .padding({ bottom: this.fullscreen ? 0 : 8 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(this.fullscreen ? BarState.Off : BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)
      .backgroundColor(this.fullscreen ? Theme.terminalBg : Color.Transparent)

      if (this.fullscreen) {
        this.fullscreenControls()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.fullscreen ? Theme.terminalBg : Color.Transparent)
  }
}
