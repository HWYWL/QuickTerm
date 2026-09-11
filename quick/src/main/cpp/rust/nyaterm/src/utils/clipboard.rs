//! Clipboard access abstraction.
//!
//! On HarmonyOS the system clipboard is owned by the ArkTS layer, so the NAPI
//! bridge injects a [`ClipboardProvider`] at startup. Until a provider is
//! registered, reads return `None` and writes return an error; the RDP
//! clipboard path treats both as benign no-ops.

use std::sync::{Mutex, OnceLock};

/// Backend-facing clipboard provider, implemented by the NAPI bridge.
pub trait ClipboardProvider: Send + Sync {
    fn read_text(&self) -> Option<String>;
    fn write_text(&self, text: &str) -> Result<(), String>;
}

static PROVIDER: OnceLock<Box<dyn ClipboardProvider>> = OnceLock::new();

/// Local clipboard text cache, pushed by the ArkTS layer whenever the system
/// clipboard changes. HarmonyOS pasteboard reads are async and cannot be
/// performed synchronously from Rust, so the bridge keeps this mirror fresh.
static LOCAL_TEXT: Mutex<Option<String>> = Mutex::new(None);

/// Installs the clipboard provider (called once by the bridge layer).
pub fn set_provider(provider: Box<dyn ClipboardProvider>) {
    let _ = PROVIDER.set(provider);
}

/// Updates the cached local clipboard text (pushed by the ArkTS layer).
pub fn update_local_text(text: String) {
    if text.is_empty() {
        return;
    }
    if let Ok(mut slot) = LOCAL_TEXT.lock() {
        *slot = Some(text);
    }
}

/// Reads clipboard text, returning `None` when unavailable or empty.
pub fn read_clipboard_text_blocking() -> Option<String> {
    // Prefer the ArkTS-pushed cache, falling back to the injected provider.
    if let Ok(slot) = LOCAL_TEXT.lock() {
        if let Some(text) = slot.as_ref() {
            if !text.is_empty() {
                return Some(text.clone());
            }
        }
    }
    PROVIDER
        .get()
        .and_then(|provider| provider.read_text())
        .filter(|text| !text.is_empty())
}

/// Writes clipboard text, returning an error when no provider is registered.
pub fn write_clipboard_text_blocking(text: String) -> Result<(), String> {
    match PROVIDER.get() {
        Some(provider) => provider.write_text(&text),
        None => Err("clipboard provider is not available".to_string()),
    }
}
