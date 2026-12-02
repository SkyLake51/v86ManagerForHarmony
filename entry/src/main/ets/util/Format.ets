/** 纯函数格式化工具，避免依赖 Intl / 区域设置。 */
export class Format {
  static pad2(value: number): string {
    return value < 10 ? '0' + value.toString() : value.toString();
  }

  static formatBytes(bytes: number): string {
    if (bytes >= 1024 * 1024 * 1024) {
      return Format.oneDecimal(bytes / 1024 / 1024 / 1024) + ' GB';
    }
    if (bytes >= 1024 * 1024) {
      return Format.oneDecimal(bytes / 1024 / 1024) + ' MB';
    }
    return Format.oneDecimal(bytes / 1024) + ' KB';
  }

  /** 返回 [数值, 单位]，用于大号数字 + 小号单位的分栏排版。 */
  static splitSize(bytes: number): Array<string> {
    if (bytes >= 1024 * 1024 * 1024) {
      return [Format.oneDecimal(bytes / 1024 / 1024 / 1024), 'GB'];
    }
    if (bytes >= 1024 * 1024) {
      return [Format.oneDecimal(bytes / 1024 / 1024), 'MB'];
    }
    return [Format.oneDecimal(bytes / 1024), 'KB'];
  }

  static formatMemory(mb: number): string {
    if (mb >= 1024) {
      return Format.oneDecimal(mb / 1024) + ' GB';
    }
    return mb.toString() + ' MB';
  }

  static oneDecimal(value: number): string {
    const rounded = Math.round(value * 10) / 10;
    if (Math.abs(rounded - Math.round(rounded)) < 0.0001) {
      return Math.round(rounded).toString();
    }
    return rounded.toString();
  }

  static uptime(totalSeconds: number): string {
    const seconds = Math.max(0, Math.floor(totalSeconds));
    const days = Math.floor(seconds / 86400);
    const hours = Math.floor((seconds % 86400) / 3600);
    const minutes = Math.floor((seconds % 3600) / 60);
    const secs = seconds % 60;
    if (days > 0) {
      return days.toString() + '.' + Format.pad2(hours) + ':' + Format.pad2(minutes) + ':' + Format.pad2(secs);
    }
    return Format.pad2(hours) + ':' + Format.pad2(minutes) + ':' + Format.pad2(secs);
  }

  static clock(totalSeconds: number): string {
    const seconds = Math.max(0, Math.floor(totalSeconds));
    const minutes = Math.floor(seconds / 60);
    return Format.pad2(minutes) + ':' + Format.pad2(seconds % 60);
  }

  static weekday(date: Date): string {
    const names: Array<string> = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
    return names[date.getDay()];
  }

  static monthDay(date: Date): string {
    return (date.getMonth() + 1).toString() + ' 月 ' + date.getDate().toString() + ' 日';
  }

  static dateHeader(date: Date): string {
    return Format.monthDay(date) + ' · ' + Format.weekday(date);
  }

  static dateTime(ms: number): string {
    const date = new Date(ms);
    return Format.pad2(date.getMonth() + 1) + '-' + Format.pad2(date.getDate()) + ' ' +
      Format.pad2(date.getHours()) + ':' + Format.pad2(date.getMinutes());
  }

  static dateTimeFull(ms: number): string {
    const date = new Date(ms);
    return date.getFullYear().toString() + '-' + Format.pad2(date.getMonth() + 1) + '-' +
      Format.pad2(date.getDate()) + ' ' + Format.pad2(date.getHours()) + ':' +
      Format.pad2(date.getMinutes()) + ':' + Format.pad2(date.getSeconds());
  }

  static isToday(ms: number): boolean {
    const date = new Date(ms);
    const now = new Date();
    return date.getFullYear() === now.getFullYear() && date.getMonth() === now.getMonth() &&
      date.getDate() === now.getDate();
  }

  static rate(bytesPerSecond: number): string {
    if (bytesPerSecond >= 1024 * 1024) {
      return Format.oneDecimal(bytesPerSecond / 1024 / 1024) + ' MB/s';
    }
    if (bytesPerSecond >= 1024) {
      return Math.round(bytesPerSecond / 1024).toString() + ' KB/s';
    }
    return Math.round(bytesPerSecond).toString() + ' B/s';
  }

  static fileLabel(path: string): string {
    const slash = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return slash >= 0 ? path.substring(slash + 1) : path;
  }

  static truncateMiddle(text: string, max: number): string {
    if (text.length <= max) {
      return text;
    }
    const keep = Math.max(4, Math.floor((max - 1) / 2));
    return text.substring(0, keep) + '…' + text.substring(text.length - keep);
  }

  static bootOrderLabel(order: string): string {
    if (order === 'hd') {
      return '硬盘优先';
    }
    if (order === 'cd') {
      return '光盘优先';
    }
    return '软盘优先';
  }
}
