//! MCP (Model Context Protocol) — stub.
//!
//! QuickTerm's MCP bridge lets AI agents (Claude Code / Codex) execute terminal
//! commands via a sidecar process. It is deferred for HarmonyOS; this stub keeps
//! `core::ai` compiling by returning "unavailable" for ephemeral credentials.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Arc;

use crate::config::AiPermissionMode;
use crate::error::{AppError, AppResult};

#[derive(Clone)]
pub struct EphemeralMcpCredential {
    pub host: String,
    pub port: u16,
    pub token: String,
    pub generation: String,
    pub sidecar_path: PathBuf,
}

impl EphemeralMcpCredential {
    pub fn env(&self) -> HashMap<String, String> {
        HashMap::from([
            ("QUICKTERM_MCP_EPHEMERAL".to_string(), "1".to_string()),
            ("QUICKTERM_MCP_HOST".to_string(), self.host.clone()),
            ("QUICKTERM_MCP_PORT".to_string(), self.port.to_string()),
            ("QUICKTERM_MCP_TOKEN".to_string(), self.token.clone()),
            ("QUICKTERM_MCP_GENERATION".to_string(), self.generation.clone()),
        ])
    }
}

pub struct McpManager;

impl McpManager {
    pub async fn create_ephemeral_credential(
        self: &Arc<Self>,
        _source: &str,
        _session_ids: Vec<String>,
        _default_session_id: Option<String>,
        _permission_mode: AiPermissionMode,
        _owner_window_label: Option<String>,
    ) -> AppResult<EphemeralMcpCredential> {
        Err(AppError::Config(
            "MCP integration is unavailable on this platform".to_string(),
        ))
    }
}
