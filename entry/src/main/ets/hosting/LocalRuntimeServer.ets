import { socket } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppPaths } from '../storage/AppPaths';
import { DiskService, PortableDiskService } from '../storage/DiskService';
import { FileUtil } from '../storage/FileUtil';
import { IsoMediaService } from '../storage/IsoMediaService';
import { VmSessionManager, SessionRuntime } from './VmSessionManager';
import { VmSessionState } from '../domain/Models';
import { Log } from '../util/Log';
import { Bytes } from '../util/Bytes';

interface HttpRequest {
  method: string;
  path: string;
  query: Map<string, string>;
  headers: Map<string, string>;
  body: Uint8Array;
}

interface ByteRange {
  start: number;
  end: number;
  partial: boolean;
}

interface TextPayload {
  text: string;
}

interface StatePayload {
  state: string;
}

interface FpsPayload {
  fps: number;
}

class ConnectionState {
  connection: socket.TCPSocketConnection;
  buffer: Uint8Array = new Uint8Array(0);
  method: string = '';
  path: string = '';
  query: Map<string, string> = new Map<string, string>();
  headers: Map<string, string> = new Map<string, string>();
  expectedLength: number = 0;
  receivedLength: number = 0;
  bodyBuffer: Uint8Array | null = null;
  stateFile: fs.File | null = null;
  stateTempPath: string = '';
  stateFinalPath: string = '';
  headersDone: boolean = false;
  responded: boolean = false;
  busy: boolean = false;

  constructor(connection: socket.TCPSocketConnection) {
    this.connection = connection;
  }
}

/**
 * 仅绑定 127.0.0.1 的本地 HTTP/1.1 服务（TCPSocketServer）。
 * 职责：
 *   /runtime/*             v86 静态资源（rawfile）
 *   /api/sessions/{id}/*   会话状态、串口、FPS、磁盘 Range/写回、state 保存/恢复
 * 安全：随机端口 + 每次启动生成的随机 token；所有会话 API 校验 token。
 */
export class LocalRuntimeServer {
  private static readonly maxHeaderBytes: number = 64 * 1024;
  private static readonly maxBodyBytes: number = 8 * 1024 * 1024;
  private static readonly maxRangeBytes: number = 8 * 1024 * 1024;
  /** 无 Range 的整段响应上限：v86 的同步软盘/ISO 缓冲会直接 GET 整个文件。 */
  private static readonly maxFullResponseBytes: number = 64 * 1024 * 1024;

  private server: socket.TCPSocketServer | null = null;
  private port: number = 0;
  private token: string = '';
  private context: common.UIAbilityContext;
  private sessions: VmSessionManager;
  private staticCache: Map<string, ArrayBuffer> = new Map<string, ArrayBuffer>();
  private stopped: boolean = false;

  constructor(context: common.UIAbilityContext, sessions: VmSessionManager) {
    this.context = context;
    this.sessions = sessions;
  }

  isRunning(): boolean {
    return this.server !== null && this.port > 0;
  }

  async start(): Promise<void> {
    if (this.server !== null) {
      return;
    }
    this.token = util.generateRandomUUID(false).replace(/-/g, '');
    const server = socket.constructTCPSocketServerInstance();
    const address: socket.NetAddress = { address: '127.0.0.1', port: 0, family: 1 };
    await server.listen(address);
    const local = await server.getLocalAddress();
    this.port = local.port === undefined ? 0 : local.port;
    if (this.port <= 0) {
      throw new Error('本地运行时服务未获得有效端口');
    }
    this.server = server;
    this.stopped = false;
    server.on('connect', (connection: socket.TCPSocketConnection) => {
      this.accept(connection);
    });
    server.on('error', (error: BusinessError) => {
      Log.exception('TCP server error', error);
    });
    Log.info('本地运行时服务已启动：127.0.0.1:' + this.port.toString());
  }

  async stop(): Promise<void> {
    this.stopped = true;
    if (this.server !== null) {
      try {
        await this.server.close();
      } catch (error) {
        Log.exception('TCP server close', error as Object);
      }
      this.server = null;
    }
    this.port = 0;
    this.staticCache.clear();
  }

  /** 生成 v86 宿主页 URL（含 token 与媒体尺寸）。 */
  runtimeUrl(sessionId: string, restore: boolean): string {
    const runtime = this.sessions.findRuntime(sessionId);
    if (runtime === null) {
      return '';
    }
    const session = runtime.session;
    const fdaSize = session.fdaPath.length > 0 && FileUtil.exists(session.fdaPath)
      ? FileUtil.size(session.fdaPath) : 0;
    const fdbSize = runtime.dataDisk !== null ? runtime.dataDisk.length : 0;
    const hdaSize = runtime.hdaDisk !== null ? runtime.hdaDisk.length : 16 * 1024 * 1024;
    Log.info('运行时磁盘：hda=' + hdaSize.toString() + '，cdrom=' +
      (runtime.cdrom !== null ? runtime.cdrom.length.toString() : '0'));
    const hdbSize = runtime.hdbDisk !== null ? runtime.hdbDisk.length : 0;
    const cdromSize = runtime.cdrom !== null ? runtime.cdrom.length : 0;
    const url = 'http://127.0.0.1:' + this.port.toString() + '/runtime/host.html' +
      '?session=' + encodeURIComponent(sessionId) +
      '&token=' + encodeURIComponent(this.token) +
      '&fdaSize=' + fdaSize.toString() +
      '&fdbSize=' + fdbSize.toString() +
      '&hdaSize=' + hdaSize.toString() +
      '&hdbSize=' + hdbSize.toString() +
      '&cdromSize=' + cdromSize.toString() +
      '&bootOrder=' + encodeURIComponent(session.bootOrder) +
      '&ne2000=' + (session.ne2000 ? '1' : '0') +
      '&acpi=' + (session.acpi ? '1' : '0') +
      '&memorySize=' + session.configuredMemoryBytes.toString() +
      '&autoSave=0' +
      (restore ? '&restore=1' : '');
    return url;
  }

  private accept(connection: socket.TCPSocketConnection): void {
    const state = new ConnectionState(connection);
    connection.on('message', (info: socket.SocketMessageInfo) => {
      this.onData(state, info.message).catch((error: BusinessError) => {
        Log.exception('HTTP 处理失败', error);
        this.closeQuietly(state);
      });
    });
    connection.on('close', () => {
      this.cleanupState(state);
    });
    connection.on('error', (error: BusinessError) => {
      Log.exception('连接错误', error);
      this.cleanupState(state);
    });
  }

  private async onData(state: ConnectionState, message: ArrayBuffer): Promise<void> {
    if (state.responded || state.busy) {
      return;
    }
    const chunk = new Uint8Array(message);
    state.buffer = LocalRuntimeServer.concat(state.buffer, chunk);
    if (!state.headersDone) {
      const headerEnd = LocalRuntimeServer.findHeaderEnd(state.buffer);
      if (headerEnd < 0) {
        if (state.buffer.length > LocalRuntimeServer.maxHeaderBytes) {
          await this.respondText(state, 431, '请求头过大');
        }
        return;
      }
      this.parseHeaders(state, headerEnd);
      const bodyPrefix = state.buffer.slice(headerEnd + 4);
      state.buffer = new Uint8Array(0);
      state.headersDone = true;
      if (state.method === 'POST') {
        if (state.expectedLength < 0 || state.expectedLength > 256 * 1024 * 1024) {
          await this.respondText(state, 413, '请求体过大');
          return;
        }
        if (this.isStatePath(state.path)) {
          const tempPath = this.stateTempPath(state.path);
          FileUtil.ensureParent(tempPath);
          FileUtil.deleteFile(tempPath);
          state.stateTempPath = tempPath;
          state.stateFinalPath = this.stateFinalPath(state.path);
          state.stateFile = fs.openSync(tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE |
            fs.OpenMode.TRUNC);
          if (bodyPrefix.length > 0) {
            fs.writeSync(state.stateFile.fd, Bytes.toArrayBuffer(bodyPrefix),
              { length: bodyPrefix.length });
            state.receivedLength += bodyPrefix.length;
          }
        } else {
          if (state.expectedLength > LocalRuntimeServer.maxBodyBytes) {
            await this.respondText(state, 413, '请求体过大');
            return;
          }
          state.bodyBuffer = new Uint8Array(state.expectedLength);
          if (bodyPrefix.length > 0) {
            const copyLength = Math.min(bodyPrefix.length, state.expectedLength);
            state.bodyBuffer.set(bodyPrefix.subarray(0, copyLength), 0);
            state.receivedLength = copyLength;
          }
        }
      }
      if (state.receivedLength >= state.expectedLength) {
        await this.complete(state);
      }
      return;
    }

    // 已解析请求头，继续接收 body。
    if (state.stateFile !== null) {
      fs.writeSync(state.stateFile.fd, message, { length: message.byteLength });
      state.receivedLength += message.byteLength;
    } else if (state.bodyBuffer !== null) {
      const remaining = state.bodyBuffer.length - state.receivedLength;
      const copyLength = Math.max(0, Math.min(chunk.length, remaining));
      if (copyLength > 0) {
        state.bodyBuffer.set(chunk.subarray(0, copyLength), state.receivedLength);
        state.receivedLength += copyLength;
      }
    } else {
      state.receivedLength += chunk.length;
    }
    if (state.receivedLength >= state.expectedLength) {
      await this.complete(state);
    }
  }

  private parseHeaders(state: ConnectionState, headerEnd: number): void {
    const headerBytes = state.buffer.slice(0, headerEnd);
    const decoder = util.TextDecoder.create('utf-8');
    const headerText = decoder.decodeToString(new Uint8Array(headerBytes));
    const lines = headerText.split('\r\n');
    const requestLine = lines.length > 0 ? lines[0] : '';
    const parts = requestLine.split(' ');
    state.method = parts.length > 0 ? parts[0].toUpperCase() : 'GET';
    const target = parts.length > 1 ? parts[1] : '/';
    const question = target.indexOf('?');
    state.path = question >= 0 ? target.substring(0, question) : target;
    state.query = LocalRuntimeServer.parseQuery(question >= 0 ? target.substring(question + 1) : '');
    for (let i = 1; i < lines.length; i++) {
      const colon = lines[i].indexOf(':');
      if (colon > 0) {
        const name = lines[i].substring(0, colon).trim().toLowerCase();
        state.headers.set(name, lines[i].substring(colon + 1).trim());
      }
    }
    const lengthText = state.headers.get('content-length');
    state.expectedLength = lengthText === undefined ? 0 : parseInt(lengthText, 10);
    if (isNaN(state.expectedLength) || state.expectedLength < 0) {
      state.expectedLength = 0;
    }
  }

  private async complete(state: ConnectionState): Promise<void> {
    state.busy = true;
    try {
      let body = new Uint8Array(0);
      if (state.bodyBuffer !== null) {
        body = state.bodyBuffer;
      }
      if (state.stateFile !== null) {
        fs.fsyncSync(state.stateFile.fd);
        fs.closeSync(state.stateFile);
        state.stateFile = null;
        FileUtil.deleteFile(state.stateFinalPath);
        FileUtil.move(state.stateTempPath, state.stateFinalPath);
        // 后台自动保存：写 marker，下次启动时走 restore=1；正常停止不写。
        if (state.query.get('resume') === '1') {
          FileUtil.writeAll(state.stateFinalPath + '.resume', new ArrayBuffer(1));
          Log.info('后台状态 marker 已写入：' + state.stateFinalPath + '.resume');
        } else {
          // 正常停止/快照保存：不要自动恢复。
          FileUtil.deleteFile(state.stateFinalPath + '.resume');
        }
      }
      const request: HttpRequest = {
        method: state.method,
        path: state.path,
        query: state.query,
        headers: state.headers,
        body: body
      };
      await this.dispatch(state, request);
    } catch (error) {
      Log.exception('请求处理异常', error as Object);
      await this.respondText(state, 500, 'internal error');
    } finally {
      state.busy = false;
    }
  }

  private async dispatch(state: ConnectionState, request: HttpRequest): Promise<void> {
    if (request.path === '/health') {
      await this.respondText(state, 200, 'ok');
      return;
    }
    if (request.path.startsWith('/runtime/')) {
      await this.serveRuntime(state, request.path.substring('/runtime/'.length));
      return;
    }
    if (!request.path.startsWith('/api/sessions/')) {
      await this.respondText(state, 404, 'not found');
      return;
    }
    const token = request.query.get('token');
    if (token === undefined || token !== this.token) {
      await this.respondText(state, 403, 'invalid token');
      return;
    }
    const rest = request.path.substring('/api/sessions/'.length);
    const slash = rest.indexOf('/');
    if (slash <= 0) {
      await this.respondText(state, 404, 'not found');
      return;
    }
    const sessionId = decodeURIComponent(rest.substring(0, slash));
    const action = rest.substring(slash + 1);
    const runtime = this.sessions.findRuntime(sessionId);
    if (runtime === null) {
      await this.respondText(state, 404, 'session not found');
      return;
    }
    await this.routeSession(state, request, runtime, action);
  }

  private async routeSession(state: ConnectionState, request: HttpRequest, runtime: SessionRuntime,
    action: string): Promise<void> {
    if (action === 'status') {
      await this.handleStatus(state, runtime, request);
      return;
    }
    if (action === 'command') {
      const command = this.sessions.takeCommand(runtime.session.id);
      await this.respondJson(state, 200, JSON.stringify({ command: command }));
      return;
    }
    if (action === 'serial') {
      if (request.method === 'POST') {
        const text = LocalRuntimeServer.readJsonString(request.body, 'text');
        runtime.session.appendSerial(text);
        await this.respondText(state, 200, 'ok');
      } else if (request.method === 'DELETE') {
        runtime.session.serialLog = '';
        await this.respondText(state, 200, 'ok');
      } else {
        await this.respondText(state, 200, runtime.session.serialLog, 'text/plain; charset=utf-8');
      }
      return;
    }
    if (action === 'host-metrics') {
      const fps = LocalRuntimeServer.readJsonNumber(request.body, 'fps');
      this.sessions.updateFps(runtime.session.id, fps);
      await this.respondText(state, 200, 'ok');
      return;
    }
    if (action === 'state') {
      if (request.method === 'POST') {
        await this.respondText(state, 200, 'ok');
      } else {
        const path = runtime.session.statePath;
        if (!FileUtil.exists(path)) {
          await this.respondText(state, 404, 'state not found');
          return;
        }
        const data = FileUtil.readAll(path);
        // 状态已经被 host 读取，marker 只消费一次。
        FileUtil.deleteFile(path + '.resume');
        await this.respondBytes(state, 200, data, 'application/octet-stream', []);
      }
      return;
    }
    if (action === 'fda') {
      const path = runtime.session.fdaPath;
      if (path.length === 0 || !FileUtil.exists(path)) {
        await this.respondText(state, 404, 'fda not found');
        return;
      }
      await this.serveFileRange(state, request, path, FileUtil.size(path));
      return;
    }
    if (action === 'fdb') {
      if (runtime.dataDisk === null) {
        await this.respondText(state, 404, 'fdb not found');
        return;
      }
      await this.serveDiskRange(state, request, runtime.dataDisk);
      return;
    }
    if (action === 'fdb/blocks') {
      await this.handleDiskWrite(state, request, runtime.dataDisk);
      return;
    }
    if (action === 'hda') {
      if (runtime.hdaDisk === null) {
        await this.respondText(state, 404, 'hda not found');
        return;
      }
      await this.serveDiskRange(state, request, runtime.hdaDisk);
      return;
    }
    if (action === 'hda/blocks') {
      await this.handleDiskWrite(state, request, runtime.hdaDisk);
      return;
    }
    if (action === 'hdb') {
      if (runtime.hdbDisk === null) {
        await this.respondText(state, 404, 'hdb not found');
        return;
      }
      await this.serveDiskRange(state, request, runtime.hdbDisk);
      return;
    }
    if (action === 'hdb/blocks') {
      await this.handleDiskWrite(state, request, runtime.hdbDisk);
      return;
    }
    if (action === 'cdrom') {
      if (runtime.cdrom === null) {
        await this.respondText(state, 404, 'cdrom not found');
        return;
      }
      await this.serveIsoRange(state, request, runtime.cdrom);
      return;
    }
    await this.respondText(state, 404, 'not found');
  }

  private async handleStatus(state: ConnectionState, runtime: SessionRuntime,
    request: HttpRequest): Promise<void> {
    const text = LocalRuntimeServer.readJsonString(request.body, 'state');
    if (text === 'Starting') {
      this.sessions.setState(runtime.session.id, VmSessionState.STARTING);
    } else if (text === 'Running') {
      this.sessions.setState(runtime.session.id, VmSessionState.RUNNING);
    } else if (text === 'Stopping') {
      this.sessions.setState(runtime.session.id, VmSessionState.STOPPING);
    } else if (text === 'Stopped') {
      this.sessions.setState(runtime.session.id, VmSessionState.STOPPED);
    } else if (text === 'Paused') {
      this.sessions.setState(runtime.session.id, VmSessionState.PAUSED);
    } else if (text === 'Error') {
      this.sessions.setState(runtime.session.id, VmSessionState.ERROR);
    } else {
      await this.respondText(state, 400, 'invalid state');
      return;
    }
    await this.respondText(state, 200, 'ok');
  }

  private async handleDiskWrite(state: ConnectionState, request: HttpRequest,
    disk: DiskService | PortableDiskService | null): Promise<void> {
    if (disk === null) {
      await this.respondText(state, 404, 'disk not found');
      return;
    }
    const offsetText = request.query.get('offset');
    if (offsetText === undefined) {
      await this.respondText(state, 400, 'invalid offset');
      return;
    }
    const offset = parseInt(offsetText, 10);
    if (isNaN(offset) || offset < 0) {
      await this.respondText(state, 400, 'invalid offset');
      return;
    }
    if (request.body.length === 0) {
      await this.respondText(state, 400, 'empty block');
      return;
    }
    try {
      disk.write(offset, Bytes.toArrayBuffer(request.body));
      await this.respondText(state, 200, 'ok');
    } catch (error) {
      Log.exception('磁盘写回失败', error as Object);
      await this.respondText(state, 400, 'write failed');
    }
  }

  private async serveDiskRange(state: ConnectionState, request: HttpRequest,
    disk: DiskService | PortableDiskService): Promise<void> {
    const range = LocalRuntimeServer.parseRange(request.headers.get('range'), disk.length);
    if (range === null) {
      await this.respondBytes(state, 416, new ArrayBuffer(0), 'application/octet-stream',
        [['Accept-Ranges', 'bytes'], ['Content-Range', 'bytes */' + disk.length.toString()]]);
      return;
    }
    const count = range.end - range.start + 1;
    let bytes: ArrayBuffer;
    try {
      bytes = disk.read(range.start, count);
    } catch (error) {
      Log.exception('磁盘读取失败 offset=' + range.start.toString() + ' count=' + count.toString(),
        error as Object);
      await this.respondText(state, 500, 'disk read failed');
      return;
    }
    await this.respondBytes(state, range.partial ? 206 : 200, bytes, 'application/octet-stream',
      LocalRuntimeServer.rangeHeaders(range, disk.length, range.partial));
  }

  private async serveIsoRange(state: ConnectionState, request: HttpRequest, media: IsoMediaService): Promise<void> {
    const range = LocalRuntimeServer.parseRange(request.headers.get('range'), media.length);
    if (range === null) {
      await this.respondBytes(state, 416, new ArrayBuffer(0), 'application/octet-stream',
        [['Accept-Ranges', 'bytes'], ['Content-Range', 'bytes */' + media.length.toString()]]);
      return;
    }
    const count = range.end - range.start + 1;
    const bytes = media.read(range.start, count);
    await this.respondBytes(state, range.partial ? 206 : 200, bytes, 'application/octet-stream',
      LocalRuntimeServer.rangeHeaders(range, media.length, range.partial));
  }

  private async serveFileRange(state: ConnectionState, request: HttpRequest, path: string,
    total: number): Promise<void> {
    const range = LocalRuntimeServer.parseRange(request.headers.get('range'), total);
    if (range === null) {
      await this.respondBytes(state, 416, new ArrayBuffer(0), 'application/octet-stream',
        [['Accept-Ranges', 'bytes'], ['Content-Range', 'bytes */' + total.toString()]]);
      return;
    }
    const count = range.end - range.start + 1;
    const bytes = FileUtil.readRange(path, range.start, count);
    await this.respondBytes(state, range.partial ? 206 : 200, bytes, 'application/octet-stream',
      LocalRuntimeServer.rangeHeaders(range, total, range.partial));
  }

  private static rangeHeaders(range: ByteRange, total: number, partial: boolean): Array<Array<string>> {
    const headers: Array<Array<string>> = [['Accept-Ranges', 'bytes']];
    if (partial) {
      headers.push(['Content-Range', 'bytes ' + range.start.toString() + '-' + range.end.toString() +
        '/' + total.toString()]);
    }
    return headers;
  }

  private async serveRuntime(state: ConnectionState, relative: string): Promise<void> {
    if (relative.length === 0 || relative.indexOf('..') >= 0 || relative.startsWith('/')) {
      await this.respondText(state, 404, 'not found');
      return;
    }
    const mime = LocalRuntimeServer.mimeType(relative);
    if (mime === '') {
      await this.respondText(state, 404, 'not found');
      return;
    }
    let content = this.staticCache.get(relative);
    if (content === undefined) {
      try {
        const raw = await this.context.resourceManager.getRawFileContent('v86/' + relative);
        const copy = new Uint8Array(raw.length);
        copy.set(raw, 0);
        content = Bytes.toArrayBuffer(copy);
        this.staticCache.set(relative, content);
      } catch (error) {
        Log.warn('静态资源不存在：' + relative);
        await this.respondText(state, 404, 'not found');
        return;
      }
    }
    const headers: Array<Array<string>> = [['Cache-Control', 'no-store']];
    if (relative.endsWith('.html')) {
      headers.push(['Content-Security-Policy', LocalRuntimeServer.contentSecurityPolicy()]);
    }
    await this.respondBytes(state, 200, content, mime, headers);
  }

  private async respondText(state: ConnectionState, status: number, text: string,
    contentType: string = 'text/plain; charset=utf-8'): Promise<void> {
    const encoder = new util.TextEncoder();
    const bytes = encoder.encodeInto(text);
    const copy = new Uint8Array(bytes.length);
    copy.set(bytes, 0);
    await this.respondBytes(state, status, Bytes.toArrayBuffer(copy), contentType, []);
  }

  private async respondJson(state: ConnectionState, status: number, text: string): Promise<void> {
    await this.respondText(state, status, text, 'application/json; charset=utf-8');
  }

  private async respondBytes(state: ConnectionState, status: number, body: ArrayBuffer,
    contentType: string, extra: Array<Array<string>>): Promise<void> {
    if (state.responded) {
      return;
    }
    state.responded = true;
    const statusText = LocalRuntimeServer.statusText(status);
    let head = 'HTTP/1.1 ' + status.toString() + ' ' + statusText + '\r\n' +
      'Content-Type: ' + contentType + '\r\n' +
      'Content-Length: ' + body.byteLength.toString() + '\r\n' +
      'Connection: close\r\n' +
      'X-Content-Type-Options: nosniff\r\n' +
      'Referrer-Policy: no-referrer\r\n' +
      'X-Frame-Options: DENY\r\n';
    for (let i = 0; i < extra.length; i++) {
      head += extra[i][0] + ': ' + extra[i][1] + '\r\n';
    }
    head += '\r\n';
    const encoder = new util.TextEncoder();
    const headBytes = encoder.encodeInto(head);
    const response = new Uint8Array(headBytes.length + body.byteLength);
    response.set(headBytes, 0);
    response.set(new Uint8Array(body), headBytes.length);
    try {
      const options: socket.TCPSendOptions = { data: Bytes.toArrayBuffer(response) };
      await state.connection.send(options);
    } catch (error) {
      Log.exception('响应发送失败', error as Object);
    }
    this.closeQuietly(state);
  }

  private closeQuietly(state: ConnectionState): void {
    this.cleanupState(state);
    state.connection.close().catch((error: Object) => {
      Log.exception('连接关闭失败', error);
    });
  }

  private cleanupState(state: ConnectionState): void {
    if (state.stateFile !== null) {
      try {
        fs.closeSync(state.stateFile);
      } catch (error) {
        Log.warn('state 临时文件关闭失败');
      }
      state.stateFile = null;
      FileUtil.deleteFile(state.stateTempPath);
    }
  }

  private isStatePath(path: string): boolean {
    return path.endsWith('/state');
  }

  private stateTempPath(path: string): string {
    const sessionId = LocalRuntimeServer.sessionIdFromPath(path);
    const runtime = this.sessions.findRuntime(sessionId);
    const base = runtime !== null ? runtime.session.statePath : AppPaths.join(AppPaths.dataRoot(), 'state');
    return base + '.tmp';
  }

  private stateFinalPath(path: string): string {
    const sessionId = LocalRuntimeServer.sessionIdFromPath(path);
    const runtime = this.sessions.findRuntime(sessionId);
    return runtime !== null ? runtime.session.statePath : AppPaths.join(AppPaths.dataRoot(), 'state');
  }

  private static sessionIdFromPath(path: string): string {
    const rest = path.substring('/api/sessions/'.length);
    const slash = rest.indexOf('/');
    return slash > 0 ? decodeURIComponent(rest.substring(0, slash)) : '';
  }

  private static parseQuery(text: string): Map<string, string> {
    const result = new Map<string, string>();
    if (text.length === 0) {
      return result;
    }
    const parts = text.split('&');
    for (let i = 0; i < parts.length; i++) {
      const equals = parts[i].indexOf('=');
      if (equals <= 0) {
        continue;
      }
      result.set(decodeURIComponent(parts[i].substring(0, equals)),
        decodeURIComponent(parts[i].substring(equals + 1)));
    }
    return result;
  }

  private static findHeaderEnd(buffer: Uint8Array): number {
    for (let i = 0; i + 3 < buffer.length; i++) {
      if (buffer[i] === 13 && buffer[i + 1] === 10 && buffer[i + 2] === 13 && buffer[i + 3] === 10) {
        return i;
      }
    }
    return -1;
  }

  private static concat(left: Uint8Array, right: Uint8Array): Uint8Array {
    if (left.length === 0) {
      return right;
    }
    if (right.length === 0) {
      return left;
    }
    const result = new Uint8Array(left.length + right.length);
    result.set(left, 0);
    result.set(right, left.length);
    return result;
  }

  private static parseRange(header: string | undefined, total: number): ByteRange | null {
    if (header === undefined || header.length === 0) {
      // v86 的异步磁盘始终带 Range；同步缓冲（软盘、小 ISO）会直接 GET 整个文件。
      // 小介质返回完整 200，大磁盘仍拒绝，避免一次读入 20 GB。
      if (total > 0 && total <= LocalRuntimeServer.maxFullResponseBytes) {
        return { start: 0, end: total - 1, partial: false };
      }
      return null;
    }
    if (!header.toLowerCase().startsWith('bytes=')) {
      return null;
    }
    const spec = header.substring('bytes='.length).split(',')[0].trim();
    const dash = spec.indexOf('-');
    if (dash < 0) {
      return null;
    }
    const startText = spec.substring(0, dash).trim();
    const endText = spec.substring(dash + 1).trim();
    let start = 0;
    let end = total - 1;
    if (startText.length === 0) {
      const suffix = parseInt(endText, 10);
      if (isNaN(suffix) || suffix <= 0) {
        return null;
      }
      start = Math.max(0, total - suffix);
    } else {
      start = parseInt(startText, 10);
      if (isNaN(start) || start < 0) {
        return null;
      }
      if (endText.length > 0) {
        end = parseInt(endText, 10);
        if (isNaN(end) || end < start) {
          return null;
        }
      }
    }
    if (start >= total || end < start) {
      return null;
    }
    end = Math.min(end, total - 1);
    if (end - start + 1 > LocalRuntimeServer.maxRangeBytes) {
      end = start + LocalRuntimeServer.maxRangeBytes - 1;
    }
    return { start: start, end: end, partial: true };
  }

  private static readJsonString(body: Uint8Array, key: string): string {
    try {
      const decoder = util.TextDecoder.create('utf-8');
      const text = decoder.decodeToString(body);
      if (key === 'state') {
        const payload = JSON.parse(text) as StatePayload;
        return payload.state === undefined ? '' : payload.state;
      }
      const payload = JSON.parse(text) as TextPayload;
      return payload.text === undefined ? '' : payload.text;
    } catch (error) {
      return '';
    }
  }

  private static readJsonNumber(body: Uint8Array, key: string): number {
    try {
      const decoder = util.TextDecoder.create('utf-8');
      const payload = JSON.parse(decoder.decodeToString(body)) as FpsPayload;
      return payload.fps === undefined ? 0 : payload.fps;
    } catch (error) {
      return 0;
    }
  }

  private static mimeType(relative: string): string {
    if (relative.endsWith('.html')) {
      return 'text/html; charset=utf-8';
    }
    if (relative.endsWith('.mjs') || relative.endsWith('.js')) {
      return 'text/javascript; charset=utf-8';
    }
    if (relative.endsWith('.wasm')) {
      return 'application/wasm';
    }
    if (relative.endsWith('.css')) {
      return 'text/css; charset=utf-8';
    }
    if (relative.endsWith('.json')) {
      return 'application/json; charset=utf-8';
    }
    if (relative.endsWith('.png')) {
      return 'image/png';
    }
    if (relative.endsWith('.ttf')) {
      return 'font/ttf';
    }
    if (relative.endsWith('.bin')) {
      return 'application/octet-stream';
    }
    return '';
  }

  private static statusText(status: number): string {
    if (status === 200) {
      return 'OK';
    }
    if (status === 204) {
      return 'No Content';
    }
    if (status === 206) {
      return 'Partial Content';
    }
    if (status === 400) {
      return 'Bad Request';
    }
    if (status === 403) {
      return 'Forbidden';
    }
    if (status === 404) {
      return 'Not Found';
    }
    if (status === 405) {
      return 'Method Not Allowed';
    }
    if (status === 409) {
      return 'Conflict';
    }
    if (status === 413) {
      return 'Payload Too Large';
    }
    if (status === 416) {
      return 'Range Not Satisfiable';
    }
    if (status === 431) {
      return 'Request Header Fields Too Large';
    }
    return 'Internal Server Error';
  }

  private static contentSecurityPolicy(): string {
    return "default-src 'self'; " +
      "script-src 'self' 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' blob:; " +
      "style-src 'self' 'unsafe-inline'; " +
      "img-src 'self' data: blob:; " +
      "media-src 'self' data: blob:; " +
      "font-src 'self' data:; " +
      "connect-src 'self'; " +
      "worker-src 'self' blob:; " +
      "object-src 'none'; " +
      "base-uri 'none'; " +
      "frame-ancestors 'none'";
  }
}
