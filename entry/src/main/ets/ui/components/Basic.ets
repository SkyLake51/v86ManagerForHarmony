import { Theme } from '../../theme/Theme';
import { Icons } from '../Icons';

export enum ButtonTone {
  PRIMARY = 0,
  GHOST = 1,
  DARK = 2,
  STEEL = 3
}

@Component
export struct AppIcon {
  @Prop kind: string = '';
  @Prop iconSize: number = 16;
  @Prop iconColor: string = Theme.ink;

  build() {
    Text(Icons.glyph(this.kind))
      .fontFamily('lucide')
      .fontSize(this.iconSize)
      .fontColor(this.iconColor)
      .textAlign(TextAlign.Center)
      .width(this.iconSize + 4)
      .height(this.iconSize + 4)
  }
}

@Component
export struct PillButton {
  @Prop label: string = '';
  @Prop icon: string = '';
  @Prop tone: ButtonTone = ButtonTone.PRIMARY;
  @Prop active: boolean = true;
  @Prop compact: boolean = false;
  onTap: () => void = () => {
  };

  private toneBackground(): string {
    if (this.tone === ButtonTone.PRIMARY) {
      return Theme.accent;
    }
    if (this.tone === ButtonTone.DARK) {
      return Theme.charcoal;
    }
    if (this.tone === ButtonTone.STEEL) {
      return '#26FFFFFF';
    }
    return '#A6FFFFFF';
  }

  private toneForeground(): string {
    if (this.tone === ButtonTone.PRIMARY) {
      return Theme.white;
    }
    if (this.tone === ButtonTone.DARK) {
      return Theme.onDark;
    }
    if (this.tone === ButtonTone.STEEL) {
      return Theme.steelInk;
    }
    return Theme.ink;
  }

  build() {
    Row({ space: 6 }) {
      if (this.icon.length > 0) {
        AppIcon({ kind: this.icon, iconSize: this.compact ? 12 : 14, iconColor: this.toneForeground() })
      }
      Text(this.label)
        .fontSize(this.compact ? 11 : 12.5)
        .fontColor(this.toneForeground())
        .maxLines(1)
    }
    .padding({
      left: this.compact ? 11 : 16,
      right: this.compact ? 11 : 16,
      top: this.compact ? 7 : 10,
      bottom: this.compact ? 7 : 10
    })
    .borderRadius(999)
    .backgroundColor(this.toneBackground())
    .opacity(this.active ? 1 : 0.45)
    .onClick(() => {
      if (this.active) {
        this.onTap();
      }
    })
  }
}

@Component
export struct CircleButton {
  @Prop icon: string = '';
  @Prop buttonSize: number = 38;
  @Prop dark: boolean = false;
  @Prop iconColor: string = Theme.ink;
  @Prop active: boolean = true;
  onTap: () => void = () => {
  };

  build() {
    Stack() {
      AppIcon({ kind: this.icon, iconSize: this.buttonSize * 0.38, iconColor: this.iconColor })
    }
    .width(this.buttonSize)
    .height(this.buttonSize)
    .borderRadius(this.buttonSize / 2)
    .backgroundColor(this.dark ? '#33FFFFFF' : '#A6FFFFFF')
    .border({ width: 1, color: this.dark ? '#26FFFFFF' : Theme.glassBorder })
    .opacity(this.active ? 1 : 0.4)
    .onClick(() => {
      if (this.active) {
        this.onTap();
      }
    })
  }
}

@Component
export struct StatusChip {
  @Prop text: string = '';
  @Prop textColor: string = Theme.running;
  @Prop backgroundTone: string = Theme.runningSoft;
  @Prop dot: boolean = true;
  @Prop compact: boolean = false;

  build() {
    Row({ space: 5 }) {
      if (this.dot) {
        Circle({ width: 5, height: 5 })
          .fill(this.textColor)
      }
      Text(this.text)
        .fontSize(this.compact ? 9 : 10)
        .fontColor(this.textColor)
    }
    .padding({ left: this.compact ? 7 : 8, right: this.compact ? 7 : 8, top: 3, bottom: 3 })
    .borderRadius(999)
    .backgroundColor(this.backgroundTone)
  }
}

@Component
export struct PageHeader {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop titleSuffix: string = '';
  @Prop showBack: boolean = false;
  @Prop compact: boolean = false;
  onBack: () => void = () => {
  };

  build() {
    Row() {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          if (this.showBack) {
            CircleButton({ icon: 'arrow-left', buttonSize: 32, onTap: () => this.onBack() })
          }
          Text(this.title)
            .fontSize(this.compact ? 27 : 38)
            .fontColor(Theme.ink)
            .letterSpacing(this.compact ? -0.4 : -0.8)
            .maxLines(1)
          if (this.titleSuffix.length > 0) {
            Text(this.titleSuffix)
              .fontSize(this.compact ? 13 : 14)
              .fontColor(Theme.accentDeep)
              .backgroundColor(Theme.accentSoft)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(999)
              .maxLines(1)
          }
        }
        .alignItems(VerticalAlign.Center)

        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(this.compact ? 11.5 : 12.5)
            .fontColor(Theme.muted)
            .maxLines(2)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }
}

/** 分段进度条：用 Canvas 绘制圆角小段，段数随宽度自适应。 */
@Component
export struct SegmentBar {
  @Prop @Watch('redraw') value: number = 0;
  @Prop barHeight: number = 6;
  @Prop fillColor: string = Theme.lime;
  @Prop trackColor: string = '#E6EBF2';
  @Prop segmentWidth: number = 5;
  @Prop gapSize: number = 4;
  @State private canvasWidth: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  redraw(): void {
    this.draw();
  }

  draw(): void {
    const width = this.canvasWidth;
    const barHeight = this.barHeight;
    if (width <= 0 || barHeight <= 0) {
      return;
    }
    this.context.clearRect(0, 0, width, barHeight);
    const segment = Math.max(1.5, this.segmentWidth);
    const gap = Math.max(1, this.gapSize);
    const stride = segment + gap;
    const count = Math.max(1, Math.floor((width + gap) / stride));
    const usedWidth = count * stride - gap;
    const startX = (width - usedWidth) / 2;
    const active = Math.round(count * Math.max(0, Math.min(1, this.value)));
    const radius = Math.min(segment, barHeight) / 2;
    for (let i = 0; i < count; i++) {
      this.context.beginPath();
      this.context.fillStyle = i < active ? this.fillColor : this.trackColor;
      this.context.roundRect(startX + i * stride, 0, segment, barHeight, radius);
      this.context.fill();
    }
  }

  build() {
    Canvas(this.context)
      .width('100%')
      .height(this.barHeight)
      .onReady(() => this.draw())
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.canvasWidth = Number(newValue.width);
        this.draw();
      })
  }
}

/** 平滑面积图；values 为逗号分隔的数值串（与桌面版一致）。 */
@Component
export struct Sparkline {
  @Prop @Watch('redraw') values: string = '';
  @Prop chartHeight: number = 56;
  @Prop strokeColor: string = Theme.accent;
  @Prop fillColor: string = '#332F6BFF';
  @Prop strokeWidth: number = 2;
  @State private canvasWidth: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  redraw(): void {
    this.draw();
  }

  private parseValues(): Array<number> {
    const result: Array<number> = [];
    const parts = this.values.split(',');
    for (let i = 0; i < parts.length; i++) {
      const value = Number(parts[i].trim());
      if (!isNaN(value)) {
        result.push(value);
      }
    }
    return result;
  }

  draw(): void {
    const width = this.canvasWidth;
    const height = this.chartHeight;
    if (width <= 4 || height <= 4) {
      return;
    }
    this.context.clearRect(0, 0, width, height);
    const values = this.parseValues();
    if (values.length < 2) {
      return;
    }
    let min = values[0];
    let max = values[0];
    for (let i = 1; i < values.length; i++) {
      min = Math.min(min, values[i]);
      max = Math.max(max, values[i]);
    }
    if (Math.abs(max - min) < 0.001) {
      max = min + 1;
    }
    const padding = Math.max(3, this.strokeWidth + 1);
    const plotWidth = width - padding * 2;
    const plotHeight = height - padding * 2;
    const xs: Array<number> = [];
    const ys: Array<number> = [];
    for (let i = 0; i < values.length; i++) {
      xs.push(padding + plotWidth * i / (values.length - 1));
      ys.push(padding + plotHeight * (1 - (values[i] - min) / (max - min)));
    }

    // 面积
    this.context.beginPath();
    this.context.moveTo(xs[0], height);
    this.context.lineTo(xs[0], ys[0]);
    for (let i = 0; i < xs.length - 1; i++) {
      const p0 = Math.max(0, i - 1);
      const p3 = Math.min(xs.length - 1, i + 2);
      const c1x = xs[i] + (xs[i + 1] - xs[p0]) / 6;
      const c1y = ys[i] + (ys[i + 1] - ys[p0]) / 6;
      const c2x = xs[i + 1] - (xs[p3] - xs[i]) / 6;
      const c2y = ys[i + 1] - (ys[p3] - ys[i]) / 6;
      this.context.bezierCurveTo(c1x, c1y, c2x, c2y, xs[i + 1], ys[i + 1]);
    }
    this.context.lineTo(xs[xs.length - 1], height);
    this.context.closePath();
    this.context.fillStyle = this.fillColor;
    this.context.fill();

    // 折线
    this.context.beginPath();
    this.context.moveTo(xs[0], ys[0]);
    for (let i = 0; i < xs.length - 1; i++) {
      const p0 = Math.max(0, i - 1);
      const p3 = Math.min(xs.length - 1, i + 2);
      const c1x = xs[i] + (xs[i + 1] - xs[p0]) / 6;
      const c1y = ys[i] + (ys[i + 1] - ys[p0]) / 6;
      const c2x = xs[i + 1] - (xs[p3] - xs[i]) / 6;
      const c2y = ys[i + 1] - (ys[p3] - ys[i]) / 6;
      this.context.bezierCurveTo(c1x, c1y, c2x, c2y, xs[i + 1], ys[i + 1]);
    }
    this.context.strokeStyle = this.strokeColor;
    this.context.lineWidth = this.strokeWidth;
    this.context.lineCap = 'round';
    this.context.lineJoin = 'round';
    this.context.stroke();

    // 末点
    this.context.beginPath();
    this.context.fillStyle = '#FFFFFF';
    this.context.arc(xs[xs.length - 1], ys[ys.length - 1], 3.6, 0, Math.PI * 2);
    this.context.fill();
    this.context.strokeStyle = this.strokeColor;
    this.context.lineWidth = 2;
    this.context.stroke();
  }

  build() {
    Canvas(this.context)
      .width('100%')
      .height(this.chartHeight)
      .onReady(() => this.draw())
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.canvasWidth = Number(newValue.width);
        this.draw();
      })
  }
}

@Component
export struct KeyValueRow {
  @Prop label: string = '';
  @Prop valueText: string = '';
  @Prop labelColor: string = Theme.muted;
  @Prop valueColor: string = Theme.ink;
  @Prop valueSize: number = 12;
  @Prop compact: boolean = false;

  build() {
    Row() {
      Text(this.label)
        .fontSize(this.compact ? 10 : 11.5)
        .fontColor(this.labelColor)
        .layoutWeight(1)
      Text(this.valueText)
        .fontSize(this.valueSize)
        .fontColor(this.valueColor)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct SectionTitle {
  @Prop text: string = '';
  @Prop textColor: string = Theme.ink;
  @Prop textSize: number = 15;

  build() {
    Text(this.text)
      .fontSize(this.textSize)
      .fontColor(this.textColor)
      .maxLines(1)
  }
}
