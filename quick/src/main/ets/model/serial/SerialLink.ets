/**
 * 外部串口链路（USB / 蓝牙 SPP）。
 *
 * HarmonyOS 不给应用开放 `/dev/tty*`（Rust 侧 `terminal_session/serial/mod.rs` 那套
 * POSIX 实现因此永远打不开设备），所以串口字节只能由 ArkTS 侧通过系统能力获取：
 *
 * * USB 串口 —— `@ohos.usbManager.serial`（API 19+，依赖设备能力
 *   `SystemCapability.USB.USBManager.Serial`，需要 USB 转串口模块）
 * * 蓝牙串口 —— `@ohos.bluetooth.socket` 的 SPP（RFCOMM，标准串口透传协议）
 *
 * 两条链路统一收敛成 {@link SerialLink}：`open()` / `write()` / `close()`，
 * 收到的字节经构造时传入的回调上抛，由页面喂进 quickterm 的「外部传输」串口会话。
 */

import { serialManager } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { abilityAccessCtrl, common, PermissionRequestResult } from '@kit.AbilityKit';
import socket from '@ohos.bluetooth.socket';
import connection from '@ohos.bluetooth.connection';

const DOMAIN: number = 0x1003;
const TAG: string = 'QTSerialLink';

/** 标准串口透传（SPP）服务 UUID，PC / 单片机端一律用这个 */
export const SPP_SERIAL_UUID: string = '00001101-0000-1000-8000-00805F9B34FB';

/** 单次读取缓冲；USB 一次最多回这么多字节 */
const READ_CHUNK: number = 4096;

/** 读超时（毫秒）：让阻塞读周期性返回，便于感知关闭 / 断开 */
const READ_TIMEOUT_MS: number = 200;

/** 连续读失败达到这个次数即判定链路已死（设备拔出 / 端口被系统回收），主动通知上层断链 */
const MAX_READ_FAILURES: number = 20;

/** 读失败后的退避（毫秒）：避免设备拔出后无间隔重试把 CPU 烧满 */
const READ_RETRY_DELAY_MS: number = 100;

function delayMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}

/** 串口链路统一接口 */
export interface SerialLink {
  /** 建立物理链路；失败时抛错（调用方负责把错误显示到终端） */
  open(): Promise<void>;
  /** 向链路写入字节，返回实际写入长度 */
  write(data: Uint8Array): Promise<number>;
  /** 关闭链路并停止读取；可重复调用 */
  close(): void;
}

/** 串口链路参数 */
export class SerialLinkOptions {
  /** USB = 端口号字符串（`SerialPort.portId`）；蓝牙 = 设备 MAC 地址 */
  deviceId: string = '';
  /** 设备展示名，仅用于日志 / 提示 */
  deviceName: string = '';
  baudRate: number = 115200;
  dataBits: number = 8;
  stopBits: number = 1;
  /** none / odd / even / mark / space */
  parity: string = 'none';
}

/** USB 串口设备 */
export class UsbSerialPortInfo {
  portId: number = 0;
  deviceName: string = '';
}

/** 已配对蓝牙设备 */
export class BtDeviceInfo {
  deviceId: string = '';
  name: string = '';
}

/* ── USB 串口 ─────────────────────────────────────────────────────────────── */

/** 波特率数字 → SDK 枚举成员（枚举只接受自身成员，不能用数字直接赋值） */
function toBaudRate(baud: number): serialManager.BaudRates {
  switch (baud) {
    case 9600: return serialManager.BaudRates.BAUDRATE_9600;
    case 19200: return serialManager.BaudRates.BAUDRATE_19200;
    case 38400: return serialManager.BaudRates.BAUDRATE_38400;
    case 57600: return serialManager.BaudRates.BAUDRATE_57600;
    case 115200: return serialManager.BaudRates.BAUDRATE_115200;
    case 230400: return serialManager.BaudRates.BAUDRATE_230400;
    case 460800: return serialManager.BaudRates.BAUDRATE_460800;
    case 921600: return serialManager.BaudRates.BAUDRATE_921600;
    case 4800: return serialManager.BaudRates.BAUDRATE_4800;
    case 2400: return serialManager.BaudRates.BAUDRATE_2400;
    case 1200: return serialManager.BaudRates.BAUDRATE_1200;
    case 300: return serialManager.BaudRates.BAUDRATE_300;
    default: return serialManager.BaudRates.BAUDRATE_115200;
  }
}

function toDataBits(bits: number): serialManager.DataBits {
  switch (bits) {
    case 5: return serialManager.DataBits.DATABIT_5;
    case 6: return serialManager.DataBits.DATABIT_6;
    case 7: return serialManager.DataBits.DATABIT_7;
    default: return serialManager.DataBits.DATABIT_8;
  }
}

function toStopBits(bits: number): serialManager.StopBits {
  return bits === 2 ? serialManager.StopBits.STOPBIT_2 : serialManager.StopBits.STOPBIT_1;
}

function toParity(parity: string): serialManager.Parity {
  switch (parity) {
    case 'odd': return serialManager.Parity.PARITY_ODD;
    case 'even': return serialManager.Parity.PARITY_EVEN;
    case 'mark': return serialManager.Parity.PARITY_MARK;
    case 'space': return serialManager.Parity.PARITY_SPACE;
    default: return serialManager.Parity.PARITY_NONE;
  }
}

/**
 * 枚举当前接入的 USB 串口。没有 USB 转串口模块（或设备不支持该能力）时返回空数组。
 */
export function listUsbSerialPorts(): UsbSerialPortInfo[] {
  const out: UsbSerialPortInfo[] = [];
  try {
    const ports = serialManager.getPortList();
    for (let i = 0; i < ports.length; i++) {
      const info = new UsbSerialPortInfo();
      info.portId = ports[i].portId;
      info.deviceName = ports[i].deviceName;
      out.push(info);
    }
  } catch (e) {
    const err = e as BusinessError;
    hilog.warn(DOMAIN, TAG, 'getPortList failed: %{public}s', JSON.stringify(err));
  }
  return out;
}

/** USB 串口链路 */
export class UsbSerialLink implements SerialLink {
  private options: SerialLinkOptions;
  private onData: (data: Uint8Array) => void;
  private onClosed: (reason: string) => void;
  private portId: number = -1;
  private closed: boolean = false;
  private pumping: boolean = false;
  private failures: number = 0;

  constructor(options: SerialLinkOptions, onData: (data: Uint8Array) => void,
              onClosed: (reason: string) => void) {
    this.options = options;
    this.onData = onData;
    this.onClosed = onClosed;
  }

  async open(): Promise<void> {
    const portId = Number.parseInt(this.options.deviceId, 10);
    if (!Number.isFinite(portId)) {
      throw new Error(`无效的 USB 串口端口号：${this.options.deviceId}`);
    }
    // 首次访问某个端口会弹系统授权框；未授权前 open 必然失败
    const granted = await serialManager.requestSerialRight(portId);
    if (!granted) {
      throw new Error('未获得该 USB 串口的访问授权');
    }
    serialManager.open(portId);
    const attr: serialManager.SerialAttribute = {
      baudRate: toBaudRate(this.options.baudRate),
      dataBits: toDataBits(this.options.dataBits),
      stopBits: toStopBits(this.options.stopBits),
      parity: toParity(this.options.parity)
    };
    serialManager.setAttribute(portId, attr);
    this.portId = portId;
    hilog.info(DOMAIN, TAG, 'usb serial opened port=%{public}d baud=%{public}d',
      portId, this.options.baudRate);
    this.pumping = true;
    this.pump();
  }

  private async pump(): Promise<void> {
    const buf = new Uint8Array(READ_CHUNK);
    while (this.pumping && !this.closed && this.portId >= 0) {
      try {
        const n = await serialManager.read(this.portId, buf, READ_TIMEOUT_MS);
        this.failures = 0;
        if (n > 0 && !this.closed) {
          this.onData(buf.slice(0, n));
        }
      } catch (e) {
        if (this.closed || !this.pumping) {
          return;
        }
        // 读超时 / 瞬时错误不算致命；但连续失败（设备拔出、端口被回收）说明链路已断，
        // 此时必须主动通知上层，否则 UI 会一直停在「已连接」而数据早已不再流动。
        const err = e as BusinessError;
        hilog.debug(DOMAIN, TAG, 'usb read: %{public}s', JSON.stringify(err));
        this.failures++;
        if (this.failures >= MAX_READ_FAILURES) {
          const detail = err.message ?? JSON.stringify(err);
          this.failAndClose(`USB 串口读取失败（设备可能已拔出）：${detail}`);
          return;
        }
        await delayMs(READ_RETRY_DELAY_MS);
      }
    }
  }

  /**
   * 链路已断：释放端口并通知上层。
   *
   * 与 {@link close} 的区别：close 是上层主动关闭（不应再回调 onClosed，否则会重复拆链路），
   * 这里则是链路自己发现故障，必须回调，让页面把标签置为「已断开」。
   */
  private failAndClose(reason: string): void {
    if (this.closed) {
      return;
    }
    this.close();
    this.onClosed(reason);
  }

  async write(data: Uint8Array): Promise<number> {
    if (this.closed || this.portId < 0) {
      return 0;
    }
    return await serialManager.write(this.portId, data);
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.pumping = false;
    const portId = this.portId;
    this.portId = -1;
    if (portId >= 0) {
      try {
        serialManager.close(portId);
        serialManager.cancelSerialRight(portId);
      } catch (e) {
        const err = e as BusinessError;
        hilog.warn(DOMAIN, TAG, 'usb close failed: %{public}s', JSON.stringify(err));
      }
    }
    hilog.info(DOMAIN, TAG, 'usb serial closed port=%{public}d', portId);
  }
}

/* ── 蓝牙串口（SPP）───────────────────────────────────────────────────────── */

/** 蓝牙设备枚举结果：devices 为空且 error 非空表示枚举失败（权限 / 蓝牙开关 / 能力问题） */
export class BtDeviceScanResult {
  devices: BtDeviceInfo[] = [];
  /** 空串表示枚举成功；非空为可直接展示给用户的失败原因 */
  error: string = '';
}

/**
 * 申请蓝牙权限（`ohos.permission.ACCESS_BLUETOOTH`，user_grant）。
 * 已授权时系统直接返回成功、不会弹框；返回是否拿到权限。
 */
export function ensureBtPermission(ctx: common.UIAbilityContext): Promise<boolean> {
  return abilityAccessCtrl.createAtManager()
    .requestPermissionsFromUser(ctx, ['ohos.permission.ACCESS_BLUETOOTH'])
    .then((res: PermissionRequestResult): boolean => {
      const ok = res.authResults.length > 0 && res.authResults[0] === 0;
      hilog.info(DOMAIN, TAG, 'ACCESS_BLUETOOTH results=%{public}s', JSON.stringify(res.authResults));
      return ok;
    });
}

/** 蓝牙错误码 → 用户可读文案 */
function btErrorText(code: number, message: string): string {
  if (code === 201) {
    return '未授权蓝牙权限，请在系统弹窗中允许后重试。';
  }
  if (code === 2900003) {
    return '系统蓝牙未开启，请先打开蓝牙。';
  }
  if (code === 801) {
    return '当前设备不支持蓝牙串口能力。';
  }
  const detail = message.length > 0 ? message : `错误码 ${code}`;
  return `蓝牙设备枚举失败：${detail}`;
}

/**
 * 枚举已配对的蓝牙设备。
 *
 * 调用前必须已获得 `ACCESS_BLUETOOTH`（user_grant），否则系统会直接报错 —— 见
 * {@link ensureBtPermission}。没有任何已配对设备是正常情况（返回空列表且 error 为空）。
 */
export function listPairedBtDevices(): BtDeviceScanResult {
  const res = new BtDeviceScanResult();
  try {
    const addrs = connection.getPairedDevices();
    for (let i = 0; i < addrs.length; i++) {
      const info = new BtDeviceInfo();
      info.deviceId = addrs[i];
      try {
        info.name = connection.getRemoteDeviceName(addrs[i]);
      } catch (e) {
        info.name = addrs[i];
      }
      res.devices.push(info);
    }
  } catch (e) {
    const err = e as BusinessError;
    res.error = btErrorText(err.code, err.message ?? '');
    hilog.warn(DOMAIN, TAG, 'getPairedDevices failed: %{public}s', JSON.stringify(err));
  }
  return res;
}

/** 蓝牙 SPP 串口链路 */
export class BtSerialLink implements SerialLink {
  private options: SerialLinkOptions;
  private onData: (data: Uint8Array) => void;
  private onClosed: (reason: string) => void;
  private clientSocket: number = -1;
  private closed: boolean = false;
  private readCb: (data: ArrayBuffer) => void;

  constructor(options: SerialLinkOptions, onData: (data: Uint8Array) => void,
              onClosed: (reason: string) => void) {
    this.options = options;
    this.onData = onData;
    this.onClosed = onClosed;
    this.readCb = (data: ArrayBuffer): void => {
      if (this.closed) {
        return;
      }
      this.onData(new Uint8Array(data));
    };
  }

  async open(): Promise<void> {
    if (this.options.deviceId === '') {
      throw new Error('未选择蓝牙串口设备');
    }
    const opts: socket.SppOptions = {
      uuid: SPP_SERIAL_UUID,
      secure: true,
      type: socket.SppType.SPP_RFCOMM
    };
    const deviceId = this.options.deviceId;
    const clientSocket = await new Promise<number>((resolve, reject) => {
      socket.sppConnect(deviceId, opts, (err: BusinessError, sock: number) => {
        if (err) {
          reject(new Error(`蓝牙串口连接失败：${err.message ?? JSON.stringify(err)}`));
          return;
        }
        resolve(sock);
      });
    });
    this.clientSocket = clientSocket;
    // 断链由系统在 socket 失效后停止投递体现，这里只挂数据回调
    socket.on('sppRead', clientSocket, this.readCb);
    hilog.info(DOMAIN, TAG, 'bt spp connected device=%{public}s sock=%{public}d',
      deviceId, clientSocket);
  }

  async write(data: Uint8Array): Promise<number> {
    if (this.closed || this.clientSocket < 0 || data.length === 0) {
      return 0;
    }
    // sppWrite 收 ArrayBuffer：必须按 byteOffset/byteLength 精确切，避免带上整个底层缓冲
    const ab = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
    await socket.sppWriteAsync(this.clientSocket, ab);
    return data.length;
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    const sock = this.clientSocket;
    this.clientSocket = -1;
    if (sock >= 0) {
      try {
        socket.off('sppRead', sock, this.readCb);
        socket.sppCloseClientSocket(sock);
      } catch (e) {
        const err = e as BusinessError;
        hilog.warn(DOMAIN, TAG, 'bt close failed: %{public}s', JSON.stringify(err));
      }
    }
    hilog.info(DOMAIN, TAG, 'bt spp closed sock=%{public}d', sock);
  }
}

/* ── 工厂 ─────────────────────────────────────────────────────────────────── */

export const SERIAL_TRANSPORT_LOCAL: string = 'local';
export const SERIAL_TRANSPORT_USB: string = 'usb';
export const SERIAL_TRANSPORT_BT: string = 'bt';

/** 传输类型 → 界面文案 */
export function serialTransportLabel(transport: string): string {
  if (transport === SERIAL_TRANSPORT_USB) {
    return 'USB 串口';
  }
  if (transport === SERIAL_TRANSPORT_BT) {
    return '蓝牙串口';
  }
  return '本机设备';
}

/** 该传输类型是否由 ArkTS 侧承载（需要 quickterm 走「外部传输」会话） */
export function isExternalSerialTransport(transport: string): boolean {
  return transport === SERIAL_TRANSPORT_USB || transport === SERIAL_TRANSPORT_BT;
}

/** 按传输类型创建链路；本机设备（/dev/tty*）返回 null —— 它由 Rust 侧直接打开 */
export function createSerialLink(options: SerialLinkOptions, transport: string,
                                 onData: (data: Uint8Array) => void,
                                 onClosed: (reason: string) => void): SerialLink | null {
  if (transport === SERIAL_TRANSPORT_USB) {
    return new UsbSerialLink(options, onData, onClosed);
  }
  if (transport === SERIAL_TRANSPORT_BT) {
    return new BtSerialLink(options, onData, onClosed);
  }
  return null;
}
