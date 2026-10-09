//! External-transport serial session.
//!
//! HarmonyOS does not expose `/dev/tty*` to applications, so a serial session
//! cannot own a POSIX device node there. Instead the ArkTS layer owns the
//! physical link — either a USB serial port (`@ohos.usbManager.serial`) or a
//! Bluetooth SPP socket (`@ohos.bluetooth.socket`) — and this session only
//! shuttles bytes between that link and the terminal core.
//!
//! * Downlink (device → terminal): [`feed_external_serial`] pushes bytes into
//!   the running session. The NAPI layer calls it from `quickSerialFeed`.
//! * Uplink (terminal → device): bytes are emitted as `serial-tx-{session_id}`
//!   events carrying base64, which ArkTS decodes and writes to the link.
//!
//! Everything else (VT decoding, output coalescing, capture, recording) reuses
//! the exact same components as the POSIX backend.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use serde_json::json;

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

use super::SerialSessionConfig;

/// Downlink queue of one live external session.
type DownlinkSender = mpsc::UnboundedSender<Result<Vec<u8>, String>>;

/// Live external sessions, keyed by session id. Registration happens *before*
/// the `session-created` event is emitted, so the frontend can start pumping
/// bytes the moment it learns the session id.
fn registry() -> &'static Mutex<HashMap<String, DownlinkSender>> {
    static REGISTRY: OnceLock<Mutex<HashMap<String, DownlinkSender>>> = OnceLock::new();
    REGISTRY.get_or_init(|| Mutex::new(HashMap::new()))
}

fn registry_lock() -> std::sync::MutexGuard<'static, HashMap<String, DownlinkSender>> {
    match registry().lock() {
        Ok(guard) => guard,
        // A panicking reader must not take the whole serial subsystem down.
        Err(poisoned) => poisoned.into_inner(),
    }
}

/// Pushes bytes received from the physical link into a running session.
///
/// Returns `false` when the session id is unknown (never created, or already
/// torn down) — the caller should then stop pumping and close the link.
pub fn feed_external_serial(session_id: &str, data: Vec<u8>) -> bool {
    if data.is_empty() {
        return true;
    }
    let guard = registry_lock();
    match guard.get(session_id) {
        Some(tx) => tx.send(Ok(data)).is_ok(),
        None => false,
    }
}

/// Creates a serial session whose byte stream comes from the ArkTS layer.
pub async fn create_external_serial_session(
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
        message: "Creating external Serial session".to_string(),
        ids: connection_id
            .as_ref()
            .map(|value| serde_json::json!({ "connection_id": value })),
        data: Some(serde_json::json!({
            "session_type": "Serial",
            "transport": config.transport,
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

    let encoding = if !config.encoding.is_empty() {
        config.encoding.clone()
    } else {
        crate::config::load_app_settings(&app)
            .map(|settings| settings.interaction.default_encoding)
            .unwrap_or_else(|_| "UTF-8".to_string())
    };

    // Register before returning: the caller emits `session-created` right after,
    // and the frontend may call `quickSerialFeed` immediately afterwards.
    let (downlink_tx, downlink_rx) = mpsc::unbounded_channel::<Result<Vec<u8>, String>>();
    registry_lock().insert(session_id.clone(), downlink_tx);

    let sid = session_id.clone();
    let mgr = manager.clone();
    tokio::spawn(async move {
        external_serial_session_task(
            app,
            sid,
            mgr,
            cmd_rx,
            output_control_tx,
            downlink_rx,
            config,
            connection_id,
            encoding,
        )
        .await;
    });

    Ok(session_id)
}

#[allow(clippy::too_many_arguments)]
async fn external_serial_session_task(
    app: AppHandle,
    session_id: String,
    manager: Arc<SessionManager>,
    mut cmd_rx: SessionCommandReceiver,
    output_control_tx: SessionCommandSender,
    mut downlink_rx: mpsc::UnboundedReceiver<Result<Vec<u8>, String>>,
    config: SerialSessionConfig,
    connection_id: Option<String>,
    encoding: String,
) {
    let tx_event = format!("serial-tx-{}", session_id);
    let output_event = format!("terminal-output-{}", session_id);
    let closed_event = format!("session-closed-{}", session_id);

    let recording_mgr: Option<Arc<RecordingManager>> = app
        .try_state::<Arc<RecordingManager>>()
        .map(|state| state.inner().clone());
    let output =
        SessionOutputCoalescer::for_app(app.clone(), output_event.clone(), output_control_tx);
    output.attach();

    let capture_processor = Arc::new(TokioMutex::new(OutputCaptureProcessor::new()));
    let mut output_decoder = TerminalOutputDecoder::new(&encoding);

    log_event(StructuredLog {
        level: StructuredLogLevel::Info,
        domain: "session.lifecycle".to_string(),
        event: "session.connected".to_string(),
        message: "External Serial session ready".to_string(),
        ids: Some(serde_json::json!({
            "session_id": session_id.clone(),
            "connection_id": connection_id.clone(),
        })),
        data: Some(serde_json::json!({
            "session_type": "Serial",
            "transport": config.transport,
            "port_path": config.port_path,
        })),
        error: None,
        client_timestamp: None,
    });

    loop {
        tokio::select! {
            item = downlink_rx.recv() => {
                match item {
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
                            format!("Serial link failed: {}", e),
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
                        let bytes = encode_terminal_input(&data, &encoding);
                        emit_uplink(&app, &tx_event, &bytes);
                    }
                    Some(SessionCommand::CaptureExec { marker_id, wrapped_command, result_tx }) => {
                        capture_processor.lock().await.register(marker_id, result_tx);
                        let bytes = encode_terminal_input(&wrapped_command, &encoding);
                        emit_uplink(&app, &tx_event, &bytes);
                    }
                    Some(SessionCommand::CancelCapture { marker_id }) => {
                        capture_processor.lock().await.cancel(&marker_id);
                    }
                    Some(SessionCommand::AckOutput { bytes }) => {
                        output.ack(bytes);
                    }
                    Some(SessionCommand::PauseOutput)
                    | Some(SessionCommand::ResumeOutput)
                    | Some(SessionCommand::Resize { .. }) => {
                        // No flow control and no terminal-size negotiation on a
                        // raw serial link; nothing to apply.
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

    registry_lock().remove(&session_id);
    output.close();
    if let Some(ref recorder) = recording_mgr {
        recorder.cleanup_session(&session_id);
    }
    manager.remove_session(&session_id).await;
    let _ = app.emit(&closed_event, ());
}

/// Emits uplink bytes to the frontend, which forwards them to the physical link.
///
/// The payload must stay a JSON *value*: `emit` serialises its argument, so passing
/// `Value::to_string()` would double-encode and the frontend would receive a JSON
/// string literal instead of an object (`info["data"]` would be `undefined`).
fn emit_uplink(app: &AppHandle, event: &str, bytes: &[u8]) {
    if bytes.is_empty() {
        return;
    }
    let payload = json!({
        "data": BASE64.encode(bytes),
        "bytes": bytes.len(),
    });
    let _ = app.emit(event, payload);
}
