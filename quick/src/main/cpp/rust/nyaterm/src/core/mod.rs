//! Backend services and shared domain logic.
//!
//! Ported from NyaTerm. Dropped for HarmonyOS / desktop-only: `vnc`,
//! `mcp`, `terminal_session::local` (PTY),
//! `terminal_session::serial` (serial port).
//!
//! Deferred to a later batch (genai): `ai` (depends on `capabilities::terminal`
//! + `mcp_protocol`).

pub mod backup;
pub mod capabilities;
pub mod capture;
pub mod cloud_sync;
pub mod history;
pub mod importer;
pub(crate) mod input;
pub mod monitoring;
pub mod network;
pub mod otp;
mod output;
pub mod portable_snapshot;
mod quick_commands;
pub mod rdp;
pub mod rdp_keyboard_capture;
mod recording;
pub mod remote_desktop;
pub mod remote_exec;
mod session;
pub mod sftp;
pub mod ssh;
pub mod ssh_config;
pub(crate) mod terminal_session;
pub mod translate;
pub mod watcher;
pub mod zmodem;

pub use cloud_sync::CloudSyncManager;
pub(crate) use output::{SessionOutputCoalescer, TerminalOutputPayload};
pub use quick_commands::{
    QuickCommandsImportResult, QuickCommandsImportSource, QuickCommandsStore,
};
pub use recording::{
    ExistingFileBehavior, InputOrigin, InputSensitivity, RecordingContext, RecordingManager,
    RecordingMode, RecordingProfile, RecordingStatus, RotationPolicy, TerminalHistorySearchRequest,
    TerminalHistorySearchResponse,
};
pub use session::{
    CwdPresentation, DynamicTitleCapabilities, SessionCommand, SessionCommandReceiver,
    SessionCommandSender, SessionHandle, SessionInfo, SessionManager, SessionReadyHook,
    SessionType, SharedCwd,
};
pub(crate) use session::{
    SessionCwdReplacement, now_session_started_at, replace_cwd_state, session_command_channel,
    update_cwd_if_changed,
};
pub use terminal_session::serial::{SerialSessionConfig, create_serial_session, list_serial_ports};
pub use terminal_session::telnet::{
    TelnetAutoLoginConfig, TelnetEnterMode, TelnetSessionConfig, TelnetStartupCommand,
    create_telnet_session,
};
