//! Structured logging core (migrated from `observability.rs`).
//!
//! Keeps the `StructuredLog` data model plus `log_event` / `log_rate_limited`.
//! `init_tracing` (file appender) and `export_diagnostics` (zip export) are
//! deferred to a later batch because they depend on `config`/`core` and the
//! tracing-subscriber / zip crates. On HarmonyOS the tracing macro is a no-op
//! until a subscriber is installed.

use std::collections::HashMap;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use serde_json::Value;
use tracing::Level;

pub const LOG_FILE_PREFIX: &str = "quickterm-diagnostics";
pub const LOG_FILE_SUFFIX: &str = "jsonl";

const RATE_LIMIT_WINDOW: Duration = Duration::from_secs(30);

lazy_static::lazy_static! {
    static ref RATE_LIMITS: Mutex<HashMap<String, RateLimitState>> = Mutex::new(HashMap::new());
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum StructuredLogLevel {
    Debug,
    Info,
    Warn,
    Error,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct FrontendLogEntry {
    #[serde(default)]
    pub timestamp: Option<String>,
    pub level: StructuredLogLevel,
    pub domain: String,
    pub event: String,
    pub message: String,
    #[serde(default)]
    pub ids: Option<Value>,
    #[serde(default)]
    pub data: Option<Value>,
    #[serde(default)]
    pub error: Option<Value>,
}

#[derive(Clone, Debug)]
pub struct StructuredLog {
    pub level: StructuredLogLevel,
    pub domain: String,
    pub event: String,
    pub message: String,
    pub ids: Option<Value>,
    pub data: Option<Value>,
    pub error: Option<Value>,
    pub client_timestamp: Option<String>,
}

#[derive(Clone, Debug)]
struct RateLimitState {
    last_emitted_at: Instant,
    suppressed_count: u32,
}

pub fn log_event(log: StructuredLog) {
    let ids = serialize_json_value(log.ids);
    let data = serialize_json_value(log.data);
    let error = serialize_json_value(log.error);
    let client_timestamp = log.client_timestamp.unwrap_or_default();
    match log.level {
        StructuredLogLevel::Debug => tracing::event!(
            Level::DEBUG,
            domain = log.domain.as_str(),
            event = log.event.as_str(),
            message = log.message.as_str(),
            ids = ids.as_deref().unwrap_or(""),
            data = data.as_deref().unwrap_or(""),
            error = error.as_deref().unwrap_or(""),
            client_timestamp = client_timestamp.as_str(),
        ),
        StructuredLogLevel::Info => tracing::event!(
            Level::INFO,
            domain = log.domain.as_str(),
            event = log.event.as_str(),
            message = log.message.as_str(),
            ids = ids.as_deref().unwrap_or(""),
            data = data.as_deref().unwrap_or(""),
            error = error.as_deref().unwrap_or(""),
            client_timestamp = client_timestamp.as_str(),
        ),
        StructuredLogLevel::Warn => tracing::event!(
            Level::WARN,
            domain = log.domain.as_str(),
            event = log.event.as_str(),
            message = log.message.as_str(),
            ids = ids.as_deref().unwrap_or(""),
            data = data.as_deref().unwrap_or(""),
            error = error.as_deref().unwrap_or(""),
            client_timestamp = client_timestamp.as_str(),
        ),
        StructuredLogLevel::Error => tracing::event!(
            Level::ERROR,
            domain = log.domain.as_str(),
            event = log.event.as_str(),
            message = log.message.as_str(),
            ids = ids.as_deref().unwrap_or(""),
            data = data.as_deref().unwrap_or(""),
            error = error.as_deref().unwrap_or(""),
            client_timestamp = client_timestamp.as_str(),
        ),
    }
}

pub fn log_rate_limited(log: StructuredLog) {
    let key = rate_limit_key(&log);
    let now = Instant::now();
    let mut should_log = true;
    let mut summary_count = None;

    {
        let mut states = RATE_LIMITS.lock().unwrap();
        match states.get_mut(&key) {
            Some(state) if now.duration_since(state.last_emitted_at) < RATE_LIMIT_WINDOW => {
                state.suppressed_count += 1;
                should_log = false;
            }
            Some(state) => {
                if state.suppressed_count > 0 {
                    summary_count = Some(state.suppressed_count);
                }
                state.last_emitted_at = now;
                state.suppressed_count = 0;
            }
            None => {
                states.insert(
                    key,
                    RateLimitState {
                        last_emitted_at: now,
                        suppressed_count: 0,
                    },
                );
            }
        }
    }

    if let Some(suppressed_count) = summary_count {
        let mut data = log
            .data
            .clone()
            .unwrap_or_else(|| Value::Object(serde_json::Map::new()));
        if let Value::Object(ref mut map) = data {
            map.insert(
                "suppressed_count".to_string(),
                Value::Number(serde_json::Number::from(suppressed_count)),
            );
            map.insert(
                "suppressed_window_seconds".to_string(),
                Value::Number(serde_json::Number::from(RATE_LIMIT_WINDOW.as_secs())),
            );
        }
        log_event(StructuredLog {
            level: log.level,
            domain: log.domain.clone(),
            event: format!("{}.suppressed", log.event),
            message: "Suppressed repeated log entries".to_string(),
            ids: log.ids.clone(),
            data: Some(data),
            error: None,
            client_timestamp: None,
        });
    }

    if should_log {
        log_event(log);
    }
}

pub fn frontend_log_to_structured(entry: FrontendLogEntry) -> StructuredLog {
    StructuredLog {
        level: entry.level,
        domain: entry.domain,
        event: entry.event,
        message: entry.message,
        ids: entry.ids,
        data: entry.data,
        error: entry.error,
        client_timestamp: entry.timestamp,
    }
}

fn serialize_json_value(value: Option<Value>) -> Option<String> {
    value.and_then(|item| serde_json::to_string(&item).ok())
}

fn rate_limit_key(log: &StructuredLog) -> String {
    let ids = log
        .ids
        .as_ref()
        .and_then(|value| serde_json::to_string(value).ok())
        .unwrap_or_default();
    let error = log
        .error
        .as_ref()
        .and_then(normalized_error_key)
        .unwrap_or_default();
    format!("{}|{}|{}", log.event, ids, error)
}

fn normalized_error_key(value: &Value) -> Option<String> {
    match value {
        Value::Null => None,
        Value::String(text) => Some(text.clone()),
        other => serde_json::to_string(other).ok(),
    }
}
