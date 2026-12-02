export enum PageKind {
  DASHBOARD = 0,
  VIRTUAL_MACHINES = 1,
  CONSOLE = 2,
  SNAPSHOTS = 3,
  SETTINGS = 4,
  CREATE_VM = 5
}

export class NavItem {
  kind: PageKind;
  label: string;
  icon: string;

  constructor(kind: PageKind, label: string, icon: string) {
    this.kind = kind;
    this.label = label;
    this.icon = icon;
  }
}

export const NAV_ITEMS: Array<NavItem> = [
  new NavItem(PageKind.DASHBOARD, '总览', 'layout-dashboard'),
  new NavItem(PageKind.VIRTUAL_MACHINES, '虚拟机', 'server'),
  new NavItem(PageKind.CONSOLE, '控制台', 'monitor-play'),
  new NavItem(PageKind.SNAPSHOTS, '快照', 'camera'),
  new NavItem(PageKind.SETTINGS, '设置', 'settings')
];
