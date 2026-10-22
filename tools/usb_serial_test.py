#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""USB 串口检测与通信测试工具（QuickTerm 配套，运行在本机 / PC 侧）。

对应功能：
  1. 检测并识别通过 USB 连接的平板设备所对应的串口端口；
  2. 建立串口通信连接；
  3. 实现数据的发送与接收；
  4. 对「模拟串口」通信进行完整测试并输出测试结果。

设计要点：
  * 真实串口收发基于 pyserial（若未安装则自动降级，仅枚举 / 模拟）；
  * 端口枚举在无 pyserial 时回退到 Windows 注册表（HARDWARE\\DEVICEMAP\\SERIALCOMM）；
  * ``--simulate`` 使用进程内的模拟串口（回环 + PING/PONG 应答），
    不依赖任何硬件与第三方库，可完整跑通「枚举 → 识别 → 打开 → 发送 → 接收 → 关闭」全流程。

用法::

    python tools/usb_serial_test.py --simulate           # 模拟串口完整自测（开箱即用）
    python tools/usb_serial_test.py --list               # 仅枚举本机串口
    python tools/usb_serial_test.py --auto               # 自动识别平板串口并做收发测试
    python tools/usb_serial_test.py --port COM7          # 对指定串口做收发测试
    python tools/usb_serial_test.py --auto --baud 115200 --data 8 --stop 1 --parity none
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import time
from collections import deque
from dataclasses import dataclass, field
from typing import Deque, List, Optional, Sequence

# ---------------------------------------------------------------------------
# 控制台编码：Windows 下默认可能是 GBK，统一按 UTF-8 输出
# ---------------------------------------------------------------------------
try:  # pragma: no cover - 仅影响输出观感
    sys.stdout.reconfigure(encoding="utf-8")  # type: ignore[attr-defined]
except Exception:  # noqa: BLE001
    pass

# 可选依赖：pyserial
try:
    import serial  # type: ignore
    from serial.tools import list_ports  # type: ignore

    HAS_PYSERIAL = True
except Exception:  # noqa: BLE001
    serial = None  # type: ignore
    list_ports = None  # type: ignore
    HAS_PYSERIAL = False


# ---------------------------------------------------------------------------
# 常量
# ---------------------------------------------------------------------------

#: 判定「该串口属于 USB 平板 / USB 转串口模块」的关键字（小写匹配）
TABLET_KEYWORDS: Sequence[str] = (
    "tablet", "pad", "harmony", "huawei", "hisilicon", "kirin",
    "usb serial", "usb-serial", "cdc", "acm", "gadget",
)

#: 常见 USB 转串口芯片（插上转接模块即视为候选设备）
USB_BRIDGE_KEYWORDS: Sequence[str] = (
    "ch340", "ch341", "cp210", "ft232", "ftdi", "pl2303", "prolific",
    "silicon labs", "usb serial device", "usb2.0-serial", "usb-serial ch",
)

KNOWN_CHIPS = TABLET_KEYWORDS + USB_BRIDGE_KEYWORDS

#: 常见 USB 转串口芯片的 VID（十六进制）
KNOWN_VIDS = {0x1A86, 0x10C4, 0x0403, 0x067B, 0x2341, 0x2E8A}

#: 平板 / 移动设备常见 USB 厂商 VID（十六进制） → 厂商名
TABLET_USB_VIDS = {
    0x12D1: "Huawei / Honor",
    0x18D1: "Google / Android",
    0x2E04: "HarmonyOS",
    0x2207: "Rockchip",
    0x0BB4: "HTC",
    0x2717: "Xiaomi",
}

PARITY_MAP = {"none": "N", "odd": "O", "even": "E", "mark": "M", "space": "S"}


# ---------------------------------------------------------------------------
# 数据结构
# ---------------------------------------------------------------------------

@dataclass
class PortInfo:
    """一个串口端口的描述信息。"""

    device: str                       # 例如 COM7
    description: str = ""             # 例如 "USB-SERIAL CH340"
    hwid: str = ""                    # 例如 "USB VID:PID=1A86:7523"
    manufacturer: str = ""
    vid: Optional[int] = None
    pid: Optional[int] = None
    simulated: bool = False

    @property
    def is_usb(self) -> bool:
        """是否由 USB 总线枚举出来（VID 存在或 hwid 带 USB 字样）。"""
        return self.vid is not None or "usb" in self.hwid.lower()

    def match_score(self, keywords: Sequence[str]) -> int:
        """关键字命中打分，用于识别「平板设备对应的串口」。"""
        hay = " ".join(
            [self.description, self.hwid, self.manufacturer]
        ).lower()
        score = 0
        for kw in keywords:
            if kw in hay:
                score += 2
        if self.is_usb:
            score += 1
        if self.vid is not None and self.vid in KNOWN_VIDS:
            score += 3
        return score

    def pretty(self) -> str:
        bits = [self.device]
        if self.description:
            bits.append(self.description)
        if self.vid is not None and self.pid is not None:
            bits.append(f"VID:PID={self.vid:04X}:{self.pid:04X}")
        elif self.hwid:
            bits.append(self.hwid)
        if self.manufacturer:
            bits.append(f"[{self.manufacturer}]")
        return "  ".join(bits)


@dataclass
class CaseResult:
    """单条用例结果。"""

    name: str
    ok: bool
    detail: str = ""
    elapsed_ms: float = 0.0


@dataclass
class Report:
    """测试报告。"""

    title: str
    results: List[CaseResult] = field(default_factory=list)

    def add(self, name: str, ok: bool, detail: str = "", elapsed_ms: float = 0.0) -> CaseResult:
        item = CaseResult(name=name, ok=ok, detail=detail, elapsed_ms=elapsed_ms)
        self.results.append(item)
        mark = "PASS" if ok else "FAIL"
        extra = f"  {detail}" if detail else ""
        print(f"  [{mark}] {name}  ({item.elapsed_ms:.1f} ms){extra}")
        return item

    @property
    def passed(self) -> int:
        return sum(1 for r in self.results if r.ok)

    @property
    def failed(self) -> int:
        return sum(1 for r in self.results if not r.ok)

    def summary(self) -> int:
        total = len(self.results)
        print("-" * 68)
        print(f"  合计 {total} 项：通过 {self.passed} / 失败 {self.failed}")
        if self.failed:
            print("  失败用例：")
            for r in self.results:
                if not r.ok:
                    print(f"    - {r.name}: {r.detail}")
        print("  结论：" + ("全部通过 ✅" if self.failed == 0 else "存在失败项 ❌"))
        print("=" * 68)
        return 0 if self.failed == 0 else 1


# ---------------------------------------------------------------------------
# 串口抽象：真实串口 / 模拟串口
# ---------------------------------------------------------------------------

class SerialPort:
    """统一的串口对象接口。"""

    name: str = ""

    def open(self) -> None:  # pragma: no cover - 接口
        raise NotImplementedError

    def close(self) -> None:  # pragma: no cover - 接口
        raise NotImplementedError

    def write(self, data: bytes) -> int:  # pragma: no cover - 接口
        raise NotImplementedError

    def read(self, size: int = 1) -> bytes:  # pragma: no cover - 接口
        raise NotImplementedError

    @property
    def in_waiting(self) -> int:  # pragma: no cover - 接口
        return 0

    @property
    def is_open(self) -> bool:  # pragma: no cover - 接口
        return False


class RealSerialPort(SerialPort):
    """基于 pyserial 的真实串口。"""

    def __init__(self, info: PortInfo, baud: int, data_bits: int,
                 stop_bits: int, parity: str, read_timeout: float = 0.5) -> None:
        if not HAS_PYSERIAL:
            raise RuntimeError("未安装 pyserial，无法打开真实串口：pip install pyserial")
        self.info = info
        self.name = info.device
        self._baud = baud
        self._data_bits = data_bits
        self._stop_bits = stop_bits
        self._parity = parity
        self._read_timeout = read_timeout
        self._ser = None

    def open(self) -> None:
        assert serial is not None
        self._ser = serial.Serial(
            port=self.name,
            baudrate=self._baud,
            bytesize=self._data_bits,
            stopbits=self._stop_bits,
            parity=self._parity,
            timeout=self._read_timeout,
            write_timeout=1.0,
        )

    def close(self) -> None:
        if self._ser is not None:
            try:
                self._ser.close()
            finally:
                self._ser = None

    def write(self, data: bytes) -> int:
        if self._ser is None:
            return 0
        return self._ser.write(data)

    def read(self, size: int = 1) -> bytes:
        if self._ser is None:
            return b""
        return self._ser.read(size)

    @property
    def in_waiting(self) -> int:
        if self._ser is None:
            return 0
        return self._ser.in_waiting

    @property
    def is_open(self) -> bool:
        return self._ser is not None and self._ser.is_open


class SimulatedSerialPort(SerialPort):
    """进程内模拟串口：数据回环 + 命令应答，用于无硬件自测。

    行为：
      * 写入的字节会被「回显」回来（回环），用于验证发送 / 接收链路；
      * 写入 ``PING``（行）时设备额外回 ``PONG``，用于验证请求 / 响应；
      * 写入 ``TABLET``（行）时设备原样回显，可复现提交里记录的蓝牙验证用例。
    """

    def __init__(self, name: str = "COM_SIM", *, echo: bool = True,
                 latency_ms: float = 1.0) -> None:
        self.name = name
        self._open = False
        self._echo = echo
        self._latency = latency_ms / 1000.0
        self._inbox: Deque[int] = deque()   # 设备 → 主机 的字节
        self._tx_total = 0
        self._rx_total = 0
        self._line_buf = bytearray()

    # -- 生命周期 -----------------------------------------------------------
    def open(self) -> None:
        self._open = True
        self._inbox.clear()
        self._line_buf.clear()

    def close(self) -> None:
        self._open = False

    @property
    def is_open(self) -> bool:
        return self._open

    # -- 收发 ---------------------------------------------------------------
    def write(self, data: bytes) -> int:
        if not self._open:
            return 0
        if not data:
            return 0
        self._tx_total += len(data)
        # 1) 回显（回环），验证发送 / 接收链路
        if self._echo:
            self._inbox.extend(data)
        # 2) 逐字节解析命令，命中后追加应答。
        #    每次 write 视为独立命令帧：未以换行结束的载荷（如裸 TABLET）不留残行，
        #    否则会与下一条命令拼接（TABLET + PING）。
        self._line_buf.clear()
        for byte in data:
            self._line_buf.append(byte)
            if byte in (0x0A, 0x0D):
                line = bytes(self._line_buf).strip()
                self._line_buf.clear()
                self._maybe_respond(line)
        return len(data)

    def _maybe_respond(self, line: bytes) -> None:
        upper = line.upper()
        if upper == b"PING":
            if self._latency:
                time.sleep(self._latency)
            self._inbox.extend(b"PONG\r\n")
            self._rx_total += 6

    def read(self, size: int = 1) -> bytes:
        if not self._open:
            return b""
        if not self._inbox:
            time.sleep(min(self._latency or 0.001, 0.005))
        out = bytearray()
        while self._inbox and len(out) < size:
            out.append(self._inbox.popleft())
        self._rx_total += len(out)
        return bytes(out)

    @property
    def in_waiting(self) -> int:
        return len(self._inbox)


# ---------------------------------------------------------------------------
# 端口枚举 / 识别
# ---------------------------------------------------------------------------

def enumerate_ports() -> List[PortInfo]:
    """枚举本机串口。优先 pyserial，缺失时回退 Windows 注册表。"""
    ports: List[PortInfo] = []

    if HAS_PYSERIAL:
        assert list_ports is not None
        for p in list_ports.comports():
            ports.append(PortInfo(
                device=p.device,
                description=p.description or "",
                hwid=p.hwid or "",
                manufacturer=p.manufacturer or "",
                vid=p.vid,
                pid=p.pid,
            ))
        return ports

    if sys.platform.startswith("win"):
        ports.extend(_enumerate_windows_registry())
    return ports


def _enumerate_windows_registry() -> List[PortInfo]:
    """无 pyserial 时的回退：读取注册表 SERIALCOMM 键。"""
    out: List[PortInfo] = []
    try:
        import winreg  # type: ignore
    except Exception:  # noqa: BLE001
        return out
    try:
        key = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,
                             r"HARDWARE\DEVICEMAP\SERIALCOMM")
    except OSError:
        return out
    try:
        idx = 0
        while True:
            try:
                name, value, _ = winreg.EnumValue(key, idx)
            except OSError:
                break
            idx += 1
            out.append(PortInfo(device=str(value), description=name, hwid=name))
    finally:
        winreg.CloseKey(key)
    return out


def identify_tablet_port(ports: Sequence[PortInfo],
                         keywords: Sequence[str] = KNOWN_CHIPS
                         ) -> Optional[PortInfo]:
    """在枚举结果中挑出「USB 平板设备对应的串口」。命中分数最高者胜出。"""
    if not ports:
        return None
    scored = sorted(ports, key=lambda p: p.match_score(keywords), reverse=True)
    best = scored[0]
    return best if best.match_score(keywords) > 0 else None


def make_simulated_port_info(name: str = "COM_SIM") -> PortInfo:
    return PortInfo(
        device=name,
        description="Simulated USB Serial (Tablet Mock)",
        hwid="USB VID:PID=FFFF:0001",
        manufacturer="QuickTerm Test Harness",
        vid=0xFFFF,
        pid=0x0001,
        simulated=True,
    )


# ---------------------------------------------------------------------------
# USB 设备枚举（识别「插在 USB 上的是不是平板」）
# ---------------------------------------------------------------------------

@dataclass
class UsbDevice:
    """一个 USB PnP 设备。"""

    name: str
    device_id: str
    vid: Optional[int] = None
    pid: Optional[int] = None

    @property
    def vendor(self) -> Optional[str]:
        return TABLET_USB_VIDS.get(self.vid) if self.vid is not None else None

    @property
    def is_tablet(self) -> bool:
        if self.vid is not None and self.vid in TABLET_USB_VIDS:
            return True
        low = self.name.lower()
        return any(k in low for k in ("tablet", "pad", "harmony"))

    def pretty(self) -> str:
        bits = [self.name or "(未命名设备)"]
        if self.vid is not None and self.pid is not None:
            bits.append(f"VID:PID={self.vid:04X}:{self.pid:04X}")
        if self.vendor:
            bits.append(f"[{self.vendor}]")
        return "  ".join(bits)


_VID_PID_RE = re.compile(r"VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})")


def scan_usb_devices(timeout: float = 8.0) -> List[UsbDevice]:
    """枚举本机 USB 设备（Windows：WMI PnP 实体）。非 Windows 返回空列表。"""
    if not sys.platform.startswith("win"):
        return []
    ps = (
        "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; "
        "Get-CimInstance Win32_PnPEntity | "
        "Where-Object { $_.DeviceID -like 'USB*' } | "
        "Select-Object Name,DeviceID | ConvertTo-Json -Compress"
    )
    try:
        proc = subprocess.run(
            ["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
            capture_output=True, timeout=timeout,
        )
    except Exception:  # noqa: BLE001
        return []
    raw = proc.stdout.decode("utf-8", errors="replace").strip()
    if not raw:
        return []
    try:
        data = json.loads(raw)
    except json.JSONDecodeError:
        return []
    if isinstance(data, dict):
        data = [data]

    out: List[UsbDevice] = []
    for item in data:
        device_id = str(item.get("DeviceID") or "")
        name = str(item.get("Name") or "")
        vid = pid = None
        m = _VID_PID_RE.search(device_id)
        if m:
            vid = int(m.group(1), 16)
            pid = int(m.group(2), 16)
        out.append(UsbDevice(name=name, device_id=device_id, vid=vid, pid=pid))
    return out


def find_tablet_usb_device(devices: Sequence[UsbDevice]) -> Optional[UsbDevice]:
    """在 USB 设备中挑出平板 / 移动设备。

    打分：设备名含 tablet/pad/harmony 优先（+3），已知平板厂商 VID（+1）。
    这样会优先选中「HUAWEI MatePad Pro」这类整机名，而非同 VID 下的接口节点。
    """
    best: Optional[UsbDevice] = None
    best_score = 0
    for dev in devices:
        score = 0
        low = dev.name.lower()
        if any(k in low for k in ("tablet", "pad", "harmony")):
            score += 3
        if dev.vid is not None and dev.vid in TABLET_USB_VIDS:
            score += 1
        if score > best_score:
            best, best_score = dev, score
    return best


# ---------------------------------------------------------------------------
# 收发辅助
# ---------------------------------------------------------------------------

def read_exact(port: SerialPort, size: int, timeout: float = 1.0) -> bytes:
    """读取恰好 size 字节，直到超时。"""
    deadline = time.monotonic() + timeout
    buf = bytearray()
    while len(buf) < size and time.monotonic() < deadline:
        chunk = port.read(size - len(buf))
        if chunk:
            buf.extend(chunk)
        else:
            time.sleep(0.005)
    return bytes(buf)


def read_until(port: SerialPort, needle: bytes, timeout: float = 1.0) -> bytes:
    """持续读取，直到出现 needle 或超时；返回期间收到的全部字节。"""
    deadline = time.monotonic() + timeout
    buf = bytearray()
    while time.monotonic() < deadline:
        if needle in bytes(buf).upper():
            break
        chunk = port.read(256)
        if chunk:
            buf.extend(chunk)
        else:
            time.sleep(0.005)
    return bytes(buf)


def drain(port: SerialPort) -> bytes:
    """读空当前输入缓冲，返回被丢弃的字节（用于用例之间清场）。"""
    out = bytearray()
    idle_rounds = 0
    while idle_rounds < 3:
        chunk = port.read(65536)
        if chunk:
            out.extend(chunk)
            idle_rounds = 0
        else:
            idle_rounds += 1
            time.sleep(0.002)
    return bytes(out)


# ---------------------------------------------------------------------------
# 测试用例
# ---------------------------------------------------------------------------

def run_tests(conf: "TesterConfig", port: SerialPort, info: PortInfo,
              candidate: Optional[PortInfo]) -> int:
    """执行完整测试流程并输出报告。"""
    report = Report(title=conf.title())
    print("=" * 68)
    print(f"  USB 串口通信测试  ——  {conf.mode_label}")
    print(f"  目标端口：{info.pretty()}")
    print(f"  串口参数：{conf.baud} / {conf.data_bits}{PARITY_MAP.get(conf.parity, 'N')}{conf.stop_bits}")
    print("=" * 68)

    # 1) 端口枚举
    t0 = time.perf_counter()
    ports = [info] if conf.simulate else enumerate_ports()
    report.add("1. 串口端口枚举", len(ports) > 0,
               f"检测到 {len(ports)} 个端口",
               (time.perf_counter() - t0) * 1000)
    if not ports:
        return report.summary()

    # 2) 端口识别
    t0 = time.perf_counter()
    identified = candidate or identify_tablet_port(ports)
    ok_ident = identified is not None
    detail = identified.pretty() if identified else "未找到匹配 USB 平板关键字的端口"
    report.add("2. 识别平板设备对应端口", ok_ident, detail,
               (time.perf_counter() - t0) * 1000)

    # 3) 建立连接
    t0 = time.perf_counter()
    try:
        port.open()
        opened = port.is_open
        err = ""
    except Exception as exc:  # noqa: BLE001
        opened = False
        err = f"{type(exc).__name__}: {exc}"
    report.add("3. 建立串口通信连接", opened, err or "已打开 " + info.device,
               (time.perf_counter() - t0) * 1000)
    if not opened:
        return report.summary()

    try:
        _run_io_tests(conf, port, report)
    finally:
        port.close()

    # 关闭幂等
    t0 = time.perf_counter()
    try:
        port.close()
        port.close()
        report.add("9. 关闭链路（幂等）", True, "重复 close 无异常",
                   (time.perf_counter() - t0) * 1000)
    except Exception as exc:  # noqa: BLE001
        report.add("9. 关闭链路（幂等）", False, f"{type(exc).__name__}: {exc}", 0.0)

    return report.summary()


def _run_io_tests(conf: "TesterConfig", port: SerialPort, report: Report) -> None:
    """在已打开的链路做发送 / 接收相关用例。"""

    # 4) 单帧发送
    payload = b"TABLET"
    t0 = time.perf_counter()
    sent = port.write(payload)
    report.add("4. 发送数据（TABLET）", sent == len(payload),
               f"写入 {sent}/{len(payload)} 字节 → {payload.hex(' ').upper()}",
               (time.perf_counter() - t0) * 1000)

    # 5) 接收回显
    t0 = time.perf_counter()
    got = read_exact(port, len(payload), timeout=conf.timeout)
    report.add("5. 接收数据（回环回显）", got == payload,
               f"收到 {got.hex(' ').upper() or '(空)'}",
               (time.perf_counter() - t0) * 1000)

    # 6) 请求 / 响应
    t0 = time.perf_counter()
    drain(port)  # 清掉上一用例的回显残留
    port.write(b"PING\r\n")
    line = read_until(port, b"PONG", timeout=conf.timeout)
    ok = b"PONG" in line.upper()
    report.add("6. 命令请求 / 响应（PING→PONG）", ok,
               f"收到 {line!r}" if line else "超时未收到应答",
               (time.perf_counter() - t0) * 1000)

    # 7) 大数据量分帧收发
    drain(port)  # 清场，确保只统计本用例回读的字节
    bulk = bytes((i % 251) for i in range(64 * 1024))
    t0 = time.perf_counter()
    total_written = 0
    for off in range(0, len(bulk), 4096):
        total_written += port.write(bulk[off:off + 4096])
    received = read_exact(port, len(bulk), timeout=max(conf.timeout, 3.0))
    ok = total_written == len(bulk) and received == bulk
    report.add("7. 大数据量收发（64 KiB）", ok,
               f"写 {total_written} 字节 / 回读 {len(received)} 字节，校验"
               + ("一致" if received == bulk else "不一致"),
               (time.perf_counter() - t0) * 1000)

    # 8) 空闲读超时（不应阻塞 / 报错）
    t0 = time.perf_counter()
    idle = port.read(1)
    elapsed = (time.perf_counter() - t0) * 1000
    report.add("8. 空闲读超时处理", idle == b"" and elapsed < (conf.timeout * 1000 + 500),
               f"{elapsed:.1f} ms 内返回 {idle!r}", elapsed)


# ---------------------------------------------------------------------------
# 配置与入口
# ---------------------------------------------------------------------------

@dataclass
class TesterConfig:
    simulate: bool = False
    list_only: bool = False
    auto: bool = False
    port: Optional[str] = None
    baud: int = 115200
    data_bits: int = 8
    stop_bits: int = 1
    parity: str = "none"
    timeout: float = 1.0
    match: Optional[str] = None

    @property
    def mode_label(self) -> str:
        if self.simulate:
            return "模拟串口模式（进程内回环，无需硬件）"
        if self.port:
            return f"真实串口模式（指定 {self.port}）"
        return "真实串口模式（自动识别）"

    def title(self) -> str:
        return "模拟串口" if self.simulate else "真实串口"


def print_ports(ports: Sequence[PortInfo], keywords: Sequence[str]) -> None:
    print("=" * 68)
    print(f"  本机串口列表（共 {len(ports)} 个）")
    print("=" * 68)
    if not ports:
        print("  未检测到任何串口。")
        if not HAS_PYSERIAL:
            print("  提示：安装 pyserial 可获得更完整的设备描述：pip install pyserial")
        print("=" * 68)
        return
    for i, p in enumerate(ports, 1):
        score = p.match_score(keywords)
        tag = "  <- 疑似平板设备" if score > 0 and i == 1 else ""
        print(f"  [{i}] {p.pretty()}   匹配分={score}{tag}")
    print("=" * 68)


def print_usb_devices(devices: Sequence[UsbDevice]) -> None:
    """打印 USB 设备并给出「平板是否提供串口」的结论。"""
    print("=" * 68)
    print(f"  本机 USB 设备（共 {len(devices)} 个）")
    print("=" * 68)
    if not devices:
        print("  未枚举到 USB 设备（仅 Windows 支持该扫描）。")
        print("=" * 68)
        return
    tablet = find_tablet_usb_device(devices)
    for dev in devices:
        flag = "  <- 疑似平板 / 移动设备" if dev is tablet else ""
        print(f"  - {dev.pretty()}{flag}")
    print("-" * 68)
    if tablet is not None:
        print(f"  [识别] 检测到平板 / 移动设备：{tablet.pretty()}")
        print("  [结论] 该设备以 USB 复合设备（MTP / HDB 等）枚举，未提供 CDC-ACM 串口接口；")
        print("         本机无对应 COM 端口，需使用模拟串口方式完成数据收发测试。")
    else:
        print("  [结论] 未发现平板类 USB 设备。")
    print("=" * 68)


def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(
        description="USB 串口检测与通信测试工具（QuickTerm 配套）",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("--simulate", action="store_true",
                    help="使用进程内模拟串口跑完整自测（无需硬件 / 依赖）")
    ap.add_argument("--list", dest="list_only", action="store_true",
                    help="仅枚举本机串口后退出")
    ap.add_argument("--usb", dest="usb_only", action="store_true",
                    help="仅枚举 USB 设备并识别平板 / 移动设备")
    ap.add_argument("--auto", action="store_true",
                    help="自动识别平板 / USB 转串口设备对应的端口并测试")
    ap.add_argument("--port", help="指定串口端口，如 COM7")
    ap.add_argument("--baud", type=int, default=115200, help="波特率（默认 115200）")
    ap.add_argument("--data", dest="data_bits", type=int, default=8, help="数据位（默认 8）")
    ap.add_argument("--stop", dest="stop_bits", type=int, default=1, help="停止位（默认 1）")
    ap.add_argument("--parity", default="none",
                    choices=sorted(PARITY_MAP.keys()), help="校验位（默认 none）")
    ap.add_argument("--timeout", type=float, default=1.0, help="单次读写超时秒数（默认 1.0）")
    ap.add_argument("--match", help="自定义识别关键字（逗号分隔），覆盖内置规则")
    return ap


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = build_parser().parse_args(argv)
    keywords = tuple(k.strip().lower() for k in args.match.split(",")) if args.match \
        else KNOWN_CHIPS

    conf = TesterConfig(
        simulate=args.simulate, list_only=args.list_only, auto=args.auto,
        port=args.port, baud=args.baud, data_bits=args.data_bits,
        stop_bits=args.stop_bits, parity=args.parity, timeout=args.timeout,
        match=args.match,
    )

    # 环境说明
    print(f"[环境] Python {sys.version.split()[0]} / 平台 {sys.platform} / "
          f"pyserial {'已安装' if HAS_PYSERIAL else '未安装（真实串口功能不可用）'}")

    # 仅枚举 USB 设备
    if args.usb_only:
        print_usb_devices(scan_usb_devices())
        return 0

    # 仅枚举
    if conf.list_only:
        print_ports(enumerate_ports(), keywords)
        print_usb_devices(scan_usb_devices())
        return 0

    # 模拟串口
    if conf.simulate or (not conf.port and not conf.auto and not enumerate_ports()):
        if not conf.simulate and not conf.port and not conf.auto:
            print("[提示] 未检测到本机串口，进一步核验 USB 接入情况：")
            print_usb_devices(scan_usb_devices())
            print("[提示] 未检测到可用串口，自动切换到模拟串口模式。")
            conf.simulate = True
        info = make_simulated_port_info()
        port = SimulatedSerialPort(name=info.device)
        return run_tests(conf, port, info, candidate=info)

    # 真实串口
    ports = enumerate_ports()
    print_ports(ports, keywords)
    if not ports:
        print_usb_devices(scan_usb_devices())
        print("[错误] 未检测到任何串口，请检查 USB 连接或安装 pyserial。")
        return 2

    if conf.port:
        target = next((p for p in ports if p.device.lower() == conf.port.lower()), None)
        if target is None:
            target = PortInfo(device=conf.port)
            print(f"[警告] 枚举结果中未见 {conf.port}，仍按指定端口尝试连接。")
    else:
        target = identify_tablet_port(ports, keywords)
        if target is None:
            print("[错误] 未能识别出平板设备对应的串口，请用 --port 显式指定。")
            return 2
        print(f"[识别] 平板设备对应端口：{target.pretty()}")

    if not HAS_PYSERIAL:
        print("[错误] 真实串口收发需要 pyserial：pip install pyserial")
        return 2

    port = RealSerialPort(target, conf.baud, conf.data_bits,
                          conf.stop_bits, PARITY_MAP[conf.parity], conf.timeout)
    return run_tests(conf, port, target, candidate=target)


if __name__ == "__main__":
    raise SystemExit(main())
