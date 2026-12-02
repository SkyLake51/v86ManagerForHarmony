/**
 * 设计 token。与桌面版 Styles/Theme.axaml 一一对应：
 * 蓝白 / 海军蓝主题，主强调 #2F6BFF。
 */
export class Theme {
  // 文字与强调
  static readonly ink: string = '#0F172A';
  static readonly inkSoft: string = '#3B4A63';
  static readonly muted: string = '#64748B';
  static readonly accent: string = '#2F6BFF';
  static readonly accentDeep: string = '#1D4ED8';
  static readonly accentSoft: string = '#E7F0FF';
  static readonly lime: string = '#5B8DFF';
  static readonly limeSoft: string = '#E7F0FF';

  // 深色面板
  static readonly charcoal: string = '#0B1B33';
  static readonly charcoalSoft: string = '#14243D';
  static readonly darkLine: string = '#23405F';
  static readonly onDark: string = '#F4F8FF';
  static readonly onDarkMuted: string = '#A9B9CC';
  static readonly onDarkFaint: string = '#7386A0';

  // 钢蓝详情卡
  static readonly steel: string = '#5B8DB8';
  static readonly steelInk: string = '#F4F8FF';
  static readonly steelInkMuted: string = '#D7E6F5';

  // 表面
  static readonly line: string = '#D8E4F3';
  static readonly white: string = '#FFFFFF';
  static readonly glass: string = '#A6FFFFFF';
  static readonly glassStrong: string = '#D9FFFFFF';
  static readonly glassBorder: string = '#B3FFFFFF';
  static readonly mist: string = '#EAF3FF';
  static readonly fieldBg: string = '#F2F7FE';
  static readonly fieldBorder: string = '#E1EAF7';

  // 状态色（语义色，不要改成纯蓝）
  static readonly running: string = '#1D4ED8';
  static readonly runningSoft: string = '#E7F0FF';
  static readonly paused: string = '#B57B12';
  static readonly pausedSoft: string = '#FBF1DD';
  static readonly stopped: string = '#7A828E';
  static readonly stoppedSoft: string = '#EEF1F5';
  static readonly danger: string = '#E5484D';

  // 深色终端
  static readonly terminalBg: string = '#081426';
  static readonly terminalInk: string = '#9BA6B2';

  // 页面渐变 #EAF3FF → #F4F9FF → #FBFDFF
  static pageGradient(): Array<[ResourceColor, number]> {
    return [[Theme.mist, 0.0], ['#F4F9FF', 0.45], ['#FBFDFF', 1.0]];
  }

  // 玻璃卡渐变 #F5FFFFFF → #D9FFFFFF
  static cardGradient(): Array<[ResourceColor, number]> {
    return [['#F5FFFFFF', 0.0], ['#D9FFFFFF', 1.0]];
  }

  // 钢蓝详情卡 #6B9BC5 → #4F7FA8
  static steelGradient(): Array<[ResourceColor, number]> {
    return [['#6B9BC5', 0.0], ['#4F7FA8', 1.0]];
  }

  // 主按钮 #4F86FF → #2F6BFF
  static accentGradient(): Array<[ResourceColor, number]> {
    return [['#4F86FF', 0.0], ['#2F6BFF', 1.0]];
  }

  static cardRadius: number = 24;
  static panelRadius: number = 28;
  static compactRadius: number = 16;
}
