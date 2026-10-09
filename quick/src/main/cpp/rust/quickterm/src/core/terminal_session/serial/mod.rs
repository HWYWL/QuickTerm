//! Serial (UART) terminal session: raw byte stream over a POSIX serial device.

use std::ffi::CString;
use std::io;
use std::os::fd::RawFd;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use serde::{Deserialize, Serialize};

use crate::bridge::{AppHandle, Emitter, Manager};
use crate::config::AiExecutionProfile;
use crate::core::capture::OutputCaptureProcessor;
use crate::core::session::{
    DynamicTitleCapabilities, SessionCommand, SessionCommandReceiver, SessionCommandSender,
    SessionHandle, SessionInfo, SessionManager, SessionReadyHook, SessionType, SharedCwd,
    session_command_channel,
};
use crate::core::terminal_session::{TerminalOutputDecoder, encode_terminal_input};
use crate::core::{RecordingManager, SessionOutputCoalescer};
use crate::error::AppResult;
use crate::observability::{StructuredLog, StructuredLogLevel, log_event};
use tokio::sync::{Mutex as TokioMutex, mpsc};

pub mod external;

pub use external::{create_external_serial_session, feed_external_serial};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SerialSessionConfig {
    pub name: String,
    pub port_path: String,
    pub baud_rate: u32,
    pub data_bits: u8,
    pub stop_bits: u8,
    pub parity: String,
    pub flow_control: String,
    pub encoding: String,
    /// Transport backend.
    ///
    /// * empty / `"posix"` — the session owns a POSIX device node under `/dev`.
    ///   Only meaningful on desktop builds; inside the HarmonyOS app sandbox an
    ///   app cannot open `/dev/tty*`, so this backend can never connect there.
    /// * `"external"` — the byte stream is pumped in from the ArkTS layer, which
    ///   bridges it to a USB serial port or a Bluetooth SPP socket.
    #[serde(default)]
    pub transport: String,
}

impl Default for SerialSessionConfig {
    fn default() -> Self {
        Self {
            name: "Serial".to_string(),
            port_path: "/dev/ttyS0".to_string(),
            baud_rate: 115200,
            data_bits: 8,
            stop_bits: 1,
            parity: "none".to_string(),
            flow_control: "none".to_string(),
            encoding: String::new(),
            transport: String::new(),
        }
    }
}

/// `true` when the config asks for the ArkTS-pumped transport rather than a
/// local device node.
pub fn is_external_transport(config: &SerialSessionConfig) -> bool {
    config.transport.eq_ignore_ascii_case("external")
}

fn baud_to_speed(baud: u32) -> libc::speed_t {
    match baud {
        50 => libc::B50,
        75 => libc::B75,
        110 => libc::B110,
        134 => libc::B134,
        150 => libc::B150,
        200 => libc::B200,
        300 => libc::B300,
        600 => libc::B600,
        1200 => libc::B1200,
        1800 => libc::B1800,
        2400 => libc::B2400,
        4800 => libc::B4800,
        9600 => libc::B9600,
        19200 => libc::B19200,
        38400 => libc::B38400,
        57600 => libc::B57600,
        115200 => libc::B115200,
        230400 => libc::B230400,
        460800 => libc::B460800,
        921600 => libc::B921600,
        _ => libc::B115200,
    }
}

fn configure_serial(fd: RawFd, config: &SerialSessionConfig) -> io::Result<()> {
    let mut tio: libc::termios = unsafe { std::mem::zeroed() };
    if unsafe { libc::tcgetattr(fd, &mut tio) } != 0 {
        return Err(io::Error::last_os_error());
    }

    // Raw mode (mirrors cfmakeraw without relying on its per-target availability).
    tio.c_iflag &= !(libc::IGNBRK
        | libc::BRKINT
        | libc::PARMRK
        | libc::ISTRIP
        | libc::INLCR
        | libc::IGNCR
        | libc::ICRNL
        | libc::IXON);
    tio.c_oflag &= !libc::OPOST;
    tio.c_lflag &= !(libc::ECHO | libc::ECHONL | libc::ICANON | libc::ISIG | libc::IEXTEN);
    tio.c_cflag &= !(libc::CSIZE | libc::PARENB | libc::CSTOPB | libc::CRTSCTS);
    tio.c_cflag |= libc::CS8;

    let speed = baud_to_speed(config.baud_rate);
    unsafe {
        libc::cfsetispeed(&mut tio, speed);
        libc::cfsetospeed(&mut tio, speed);
    }

    tio.c_cflag &= !libc::CSIZE;
    tio.c_cflag |= match config.data_bits {
        5 => libc::CS5,
        6 => libc::CS6,
        7 => libc::CS7,
        _ => libc::CS8,
    };

    if config.stop_bits == 2 {
        tio.c_cflag |= libc::CSTOPB;
    }

    match config.parity.as_str() {
        "odd" => {
            tio.c_cflag |= libc::PARENB | libc::PARODD;
        }
        "even" => {
            tio.c_cflag |= libc::PARENB;
        }
        "mark" => {
            // Linux 粘性校验（CMSPAR）：空闲时保持 mark（1）
            tio.c_cflag |= libc::PARENB | libc::PARODD | libc::CMSPAR;
        }
        "space" => {
            // Linux 粘性校验：空闲时保持 space（0）
            tio.c_cflag |= libc::PARENB | libc::CMSPAR;
        }
        _ => {}
    }

    tio.c_iflag &= !(libc::IXON | libc::IXOFF | libc::IXANY);
    match config.flow_control.as_str() {
        "hardware" => {
            tio.c_cflag |= libc::CRTSCTS;
        }
        "software" => {
            tio.c_iflag |= libc::IXON | libc::IXOFF;
        }
        _ => {}
    }

    // Blocking read, return as soon as at least one byte is available.
    tio.c_cc[libc::VMIN as usize] = 1;
    tio.c_cc[libc::VTIME as usize] = 0;

    if unsafe { libc::tcsetattr(fd, libc::TCSANOW, &tio) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

fn open_serial_port(config: &SerialSessionConfig) -> io::Result<RawFd> {
    let path = CString::new(config.port_path.as_str())
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "invalid serial device path"))?;
    let flags = libc::O_RDWR | libc::O_NOCTTY | libc::O_CLOEXEC;
    let fd = unsafe { libc::open(path.as_ptr(), flags) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    if let Err(e) = configure_serial(fd, config) {
        unsafe { libc::close(fd) };
        return Err(e);
    }
    Ok(fd)
}

/// Enumerates serial device nodes visible under `/dev` (ttyS/ttyUSB/ttyACM/ttyAMA/...).
pub fn list_serial_ports() -> Vec<String> {
    const PREFIXES: [&str; 7] = ["ttyS", "ttyUSB", "ttyACM", "ttyAMA", "ttyXRUSB", "ttymxc", "ttyTHS"];
    let mut ports: Vec<String> = Vec::new();
    if let Ok(entries) = std::fs::read_dir("/dev") {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if PREFIXES.iter().any(|p| name.starts_with(p)) {
                ports.push(format!("/dev/{}", name));
            }
        }
    }
    ports.sort();
    ports.dedup();
    ports
}

pub async fn create_serial_session(
    app: AppHandle,
    manager: Arc<SessionManager>,
    config: SerialSessionConfig,
    connection_id: Option<String>,
    owner_window_label: Option<String>,
    session_ready_hook: Option<SessionReadyHook>,
) -> AppResult<String> {
    log_event(StructuredLog {
        level: StructuredLogLevel::Info,
        domain: "session.lifecycle".to_string(),
        event: "session.create_start".to_string(),
        message: "Creating Serial session".to_string(),
        ids: connection_id
            .as_ref()
            .map(|value| serde_json::json!({ "connection_id": value })),
        data: Some(serde_json::json!({
            "session_type": "Serial",
            "port_path": config.port_path,
            "baud_rate": config.baud_rate,
        })),
        error: None,
        client_timestamp: None,
    });

    let session_id = uuid::Uuid::new_v4().to_string();
    let (cmd_tx, cmd_rx) = session_command_channel(session_id.clone());
    let output_control_tx = cmd_tx.clone();

    let session_info = SessionInfo {
        id: session_id.clone(),
        name: config.name.clone(),
        session_type: SessionType::Serial,
        started_at: crate::core::now_session_started_at(),
        connection_id: connection_id.clone(),
        connected: true,
        owner_window_label,
        ai_execution_profile: AiExecutionProfile::SendOnly,
        injection_active: false,
        dynamic_title_capabilities: DynamicTitleCapabilities::default(),
        remote_file_browser_enabled: false,
        remote_stats_enabled: false,
        ssh_profile: None,
    };

    let cwd: SharedCwd = Arc::new(tokio::sync::Mutex::new(Default::default()));
    let session_handle = SessionHandle {
        info: session_info.clone(),
        cmd_tx,
        startup_input_barrier: None,
        ssh_config: None,
        ssh_handle: None,
        cwd,
        remote_fs: None,
    };
    manager.add_session(session_handle).await;
    if let Some(hook) = session_ready_hook.as_ref() {
        hook(&session_info);
    }

    let sid = session_id.clone();
    let mgr = manager.clone();
    let encoding = if !config.encoding.is_empty() {
        config.encoding.clone()
    } else {
        crate::config::load_app_settings(&app)
            .map(|settings| settings.interaction.default_encoding)
            .unwrap_or_else(|_| "UTF-8".to_string())
    };

    tokio::spawn(async move {
        serial_session_task(app, sid, mgr, cmd_rx, output_control_tx, config, connection_id, encoding)
            .await;
    });

    Ok(session_id)
}

async fn serial_session_task(
    app: AppHandle,
    session_id: String,
    manager: Arc<SessionManager>,
    mut cmd_rx: SessionCommandReceiver,
    output_control_tx: SessionCommandSender,
    config: SerialSessionConfig,
    connection_id: Option<String>,
    encoding: String,
) {
    let port_path = config.port_path.clone();

    let fd = match open_serial_port(&config) {
        Ok(fd) => fd,
        Err(e) => {
            log_event(StructuredLog {
                level: StructuredLogLevel::Error,
                domain: "session.lifecycle".to_string(),
                event: "session.connection_failed".to_string(),
                message: "Serial open failed".to_string(),
                ids: Some(serde_json::json!({
                    "session_id": session_id.clone(),
                    "connection_id": connection_id.clone(),
                })),
                data: Some(serde_json::json!({
                    "session_type": "Serial",
                    "port_path": port_path,
                })),
                error: Some(serde_json::json!({ "message": e.to_string() })),
                client_timestamp: None,
            });
            let _ = app.emit(
                &format!("session-error-{}", session_id),
                format!("Serial open failed: {}", e),
            );
            let _ = app.emit(&format!("session-closed-{}", session_id), ());
            manager.remove_session(&session_id).await;
            return;
        }
    };

    let output_event = format!("terminal-output-{}", session_id);
    let closed_event = format!("session-closed-{}", session_id);
    let recording_mgr: Option<Arc<RecordingManager>> = app
        .try_state::<Arc<RecordingManager>>()
        .map(|state| state.inner().clone());
    let output = SessionOutputCoalescer::for_app(app.clone(), output_event.clone(), output_control_tx);
    output.attach();

    let capture_processor = Arc::new(TokioMutex::new(OutputCaptureProcessor::new()));
    let mut output_decoder = TerminalOutputDecoder::new(&encoding);

    let (read_tx, mut read_rx) = mpsc::unbounded_channel::<Result<Vec<u8>, String>>();
    let pause_flag = Arc::new(AtomicBool::new(false));
    let pause_flag_reader = pause_flag.clone();
    let read_fd = fd;

    // Blocking reader thread: the serial fd is opened in blocking mode, so a
    // dedicated std thread performs the read and forwards bytes over a tokio
    // channel into the async command loop.
    let reader_thread = std::thread::spawn(move || {
        let mut buf = [0u8; 4096];
        loop {
            let n = unsafe {
                libc::read(read_fd, buf.as_mut_ptr() as *mut libc::c_void, buf.len())
            };
            if n < 0 {
                let err = io::Error::last_os_error();
                if err.kind() == io::ErrorKind::Interrupted {
                    continue;
                }
                let _ = read_tx.send(Err(format!("read error: {}", err)));
                break;
            }
            if n == 0 {
                let _ = read_tx.send(Err("serial device closed".to_string()));
                break;
            }
            if pause_flag_reader.load(Ordering::Relaxed) {
                continue;
            }
            let _ = read_tx.send(Ok(buf[..n as usize].to_vec()));
        }
    });

    loop {
        tokio::select! {
            read_result = read_rx.recv() => {
                match read_result {
                    Some(Ok(data)) => {
                        let mut text = output_decoder.decode(&data);
                        let mut proc = capture_processor.lock().await;
                        if proc.has_active() {
                            text = proc.process(&text);
                        }
                        drop(proc);
                        if !text.is_empty() {
                            if let Some(ref recorder) = recording_mgr {
                                recorder.write_output(&session_id, &text);
                            }
                            output.push_owned(text);
                        }
                    }
                    Some(Err(e)) => {
                        let _ = app.emit(
                            &format!("session-error-{}", session_id),
                            format!("Serial read failed: {}", e),
                        );
                        break;
                    }
                    None => break,
                }
            }
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(SessionCommand::AttachConfirmed { ack }) => {
                        output.attach_confirmed(ack);
                    }
                    Some(SessionCommand::DetachRenderer) => {
                        output.detach();
                    }
                    Some(SessionCommand::Write { data, .. }) => {
                        let send_data = encode_terminal_input(&data, &encoding);
                        let write_fd = fd;
                        let write_result = tokio::task::spawn_blocking(move || {
                            let mut written = 0;
                            while written < send_data.len() {
                                let n = unsafe {
                                    libc::write(
                                        write_fd,
                                        send_data[written..].as_ptr() as *const libc::c_void,
                                        send_data.len() - written,
                                    )
                                };
                                if n < 0 {
                                    let err = io::Error::last_os_error();
                                    if err.kind() == io::ErrorKind::Interrupted {
                                        continue;
                                    }
                                    return Err(err);
                                }
                                written += n as usize;
                            }
                            Ok(())
                        })
                        .await;
                        match write_result {
                            Ok(Ok(())) => {}
                            Ok(Err(e)) => {
                                let _ = app.emit(
                                    &format!("session-error-{}", session_id),
                                    format!("Serial write failed: {}", e),
                                );
                                break;
                            }
                            Err(_) => break,
                        }
                    }
                    Some(SessionCommand::CaptureExec { marker_id, wrapped_command, result_tx }) => {
                        capture_processor.lock().await.register(marker_id, result_tx);
                        let send_command = encode_terminal_input(&wrapped_command, &encoding);
                        let write_fd = fd;
                        let _ = tokio::task::spawn_blocking(move || {
                            let mut written = 0;
                            while written < send_command.len() {
                                let n = unsafe {
                                    libc::write(
                                        write_fd,
                                        send_command[written..].as_ptr() as *const libc::c_void,
                                        send_command.len() - written,
                                    )
                                };
                                if n < 0 {
                                    let err = io::Error::last_os_error();
                                    if err.kind() == io::ErrorKind::Interrupted {
                                        continue;
                                    }
                                    break;
                                }
                                written += n as usize;
                            }
                        })
                        .await;
                    }
                    Some(SessionCommand::CancelCapture { marker_id }) => {
                        capture_processor.lock().await.cancel(&marker_id);
                    }
                    Some(SessionCommand::PauseOutput) => {
                        pause_flag.store(true, Ordering::Relaxed);
                    }
                    Some(SessionCommand::ResumeOutput) => {
                        pause_flag.store(false, Ordering::Relaxed);
                    }
                    Some(SessionCommand::AckOutput { bytes }) => {
                        output.ack(bytes);
                    }
                    Some(SessionCommand::Resize { .. }) => {
                        // Serial has no terminal-size negotiation; ignore.
                    }
                    Some(SessionCommand::ZmodemAcceptDownload { .. })
                    | Some(SessionCommand::ZmodemAcceptUpload { .. })
                    | Some(SessionCommand::ZmodemCancel) => {
                        // ZMODEM is not supported over serial; ignore.
                    }
                    Some(SessionCommand::Close) | None => {
                        break;
                    }
                }
            }
        }
    }

    unsafe { libc::close(fd) };
    output.close();
    drop(reader_thread);
    if let Some(ref recorder) = recording_mgr {
        recorder.cleanup_session(&session_id);
    }
    manager.remove_session(&session_id).await;
    let _ = app.emit(&closed_event, ());
}
