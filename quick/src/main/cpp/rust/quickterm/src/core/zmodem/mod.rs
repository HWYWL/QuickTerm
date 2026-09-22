//! ZMODEM (lrzsz) file transfer detection and protocol handling.
//!
//! Intercepts ZMODEM init headers in the raw terminal byte stream and drives
//! file transfers using the `zmodem2` state-machine crate. Each session's
//! I/O loop creates a [`ZmodemDetector`] that scans bytes **before** they are
//! converted to lossy UTF-8. When a ZMODEM session is confirmed the detector
//! transitions to an active [`ZmodemTransfer`] that owns the protocol state.

use serde::Serialize;
use std::io::{BufWriter, Read, Seek, SeekFrom, Write};
use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

// ZMODEM protocol constants for header detection.
const ZPAD: u8 = 0x2A; // '*'
const ZDLE: u8 = 0x18; // CAN / Ctrl-X
const ZHEX: u8 = 0x42; // 'B'
const ZBIN: u8 = 0x41; // 'A'
const ZBIN32: u8 = 0x43; // 'C'

/// Minimum header bytes: ZPAD ZPAD ZDLE (ZHEX|ZBIN|ZBIN32)
const ZMODEM_HEADER_LEN: usize = 4;

/// Five consecutive CAN (0x18) bytes **from the remote** mean it aborted.
/// 这是接收判定的阈值，不能提高：lrzsz 的对端中止就是 5 个，抬高到 8 会漏判而把会话挂住。
const CANCEL_SEQ_LEN: usize = 5;

/// 我们**发出**的中止序列长度：规格给的是 8 个连续 CAN（见 `cancel_sequence`），
/// 比 5 个更保险，且与上面的接收阈值互不影响。
const CANCEL_SEND_LEN: usize = 8;

const ZMODEM_PROGRESS_INTERVAL: Duration = Duration::from_millis(100);
const ZMODEM_PROGRESS_BYTES: u64 = 256 * 1024;
const ZMODEM_FINISH_DRAIN_IDLE: Duration = Duration::from_millis(250);
/// 取消传输后最多丢弃多久的远端输出（见 `ZmodemAbortDrain`）。硬上限：即使对端一直
/// 不安静，也不能无限期吞掉终端输出，否则用户会以为终端死了。
const ZMODEM_ABORT_DRAIN_MAX: Duration = Duration::from_millis(1500);
const ZMODEM_FILE_WRITE_BUFFER_SIZE: usize = 1024 * 1024;

include!("types.rs");
include!("detector.rs");
include!("transfer.rs");
include!("filename.rs");
include!("tests.rs");
