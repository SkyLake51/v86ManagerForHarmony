/**
 * 窗口布局指标的唯一计算入口。
 * 页面不要再用裸的 windowWidth 判断方向；P1 迁移时逐步改用 sizeClass。
 */
export enum WindowSizeClass {
  COMPACT = 0,
  MEDIUM = 1,
  EXPANDED = 2
}

export class WindowMetrics {
  /** 兼容旧页面：手机/小平板单列布局的宽度上限。 */
  static readonly compactMaxWidth: number = 860;

  static isCompact(width: number): boolean {
    return width < WindowMetrics.compactMaxWidth;
  }

  static isLandscape(width: number, height: number): boolean {
    return width > height;
  }

  /** 600 vp 起使用顶部导航；手机竖屏仍用底部导航。 */
  static useTopNav(width: number): boolean {
    return width >= 600;
  }

  /** 中等宽度（手机横屏、小平板竖屏）顶部导航只显示图标。 */
  static isMedium(width: number): boolean {
    return width >= 600 && width < 900;
  }

  static sizeClass(width: number): WindowSizeClass {
    if (width < 600) {
      return WindowSizeClass.COMPACT;
    }
    if (width < 900) {
      return WindowSizeClass.MEDIUM;
    }
    return WindowSizeClass.EXPANDED;
  }
}
