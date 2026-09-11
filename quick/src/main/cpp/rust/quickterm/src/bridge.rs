//! Bridge types replacing Tauri's `AppHandle` / `Emitter` / `Manager` / `State`.
//!
//! Provides API-compatible equivalents so that ported `core` code only needs its
//! imports re-pointed from `tauri::` to `crate::bridge::`:
//!
//! - `Emitter::emit` → serializes the payload and forwards it to the configured
//!   `EventEmitter` (implemented by the NAPI bridge via TSFN). No-op when absent.
//! - `Manager::state` / `Manager::try_state` → a global `Any`-typed registry that
//!   replaces Tauri's `.manage()` state system.
//! - `State<T>` mirrors Tauri's `State` wrapper (`inner()` returns `&T`).

use std::any::{Any, TypeId};
use std::collections::HashMap;
use std::ops::Deref;
use std::sync::{Arc, OnceLock, RwLock};

use serde::Serialize;

/// Backend → frontend event sink, implemented by the NAPI bridge via TSFN.
pub trait EventEmitter: Send + Sync {
    fn emit(&self, event: &str, payload: &str);
}

pub type SharedEmitter = Arc<dyn EventEmitter>;

static STATES: OnceLock<RwLock<HashMap<TypeId, Arc<dyn Any + Send + Sync>>>> = OnceLock::new();
static EMITTER: OnceLock<SharedEmitter> = OnceLock::new();

/// Registers a global singleton (equivalent to Tauri's `.manage(value)`).
pub fn manage<T: Any + Send + Sync>(value: T) {
    let states = STATES.get_or_init(|| RwLock::new(HashMap::new()));
    states
        .write()
        .unwrap()
        .insert(TypeId::of::<T>(), Arc::new(value));
}

/// Installs the backend → frontend event sink.
pub fn set_emitter(emitter: SharedEmitter) {
    let _ = EMITTER.set(emitter);
}

/// Mirrors Tauri's `State<T>` wrapper.
pub struct State<T: ?Sized>(Arc<T>);

impl<T: ?Sized> State<T> {
    pub fn inner(&self) -> &T {
        &self.0
    }
}

impl<T: ?Sized> Deref for State<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.0
    }
}

static APP_VERSION: OnceLock<String> = OnceLock::new();

pub fn set_app_version(version: String) {
    let _ = APP_VERSION.set(version);
}

pub struct PackageInfo {
    pub version: String,
}

#[derive(Clone, Copy, Default)]
pub struct AppHandle;

impl AppHandle {
    /// Mirrors Tauri's `AppHandle::package_info()` (version lookup subset).
    pub fn package_info(&self) -> PackageInfo {
        PackageInfo {
            version: APP_VERSION
                .get()
                .cloned()
                .unwrap_or_else(|| "0.0.0".to_string()),
        }
    }
}

/// Mirrors Tauri's `Emitter` trait.
pub trait Emitter {
    fn emit<S: Serialize + Clone>(&self, event: &str, payload: S) -> Result<(), String>;
}

/// Mirrors Tauri's `Manager` trait (state lookup subset).
pub trait Manager {
    fn state<T: Any + Send + Sync>(&self) -> State<T>;
    fn try_state<T: Any + Send + Sync>(&self) -> Option<State<T>>;
}

impl Emitter for AppHandle {
    fn emit<S: Serialize + Clone>(&self, event: &str, payload: S) -> Result<(), String> {
        if let Some(emitter) = EMITTER.get() {
            let json = serde_json::to_string(&payload).map_err(|e| e.to_string())?;
            emitter.emit(event, &json);
        }
        Ok(())
    }
}

impl Manager for AppHandle {
    fn state<T: Any + Send + Sync>(&self) -> State<T> {
        self.try_state::<T>().expect("bridge state not managed")
    }

    fn try_state<T: Any + Send + Sync>(&self) -> Option<State<T>> {
        let states = STATES.get()?;
        let guard = states.read().unwrap();
        let arc = guard.get(&TypeId::of::<T>())?.clone();
        Some(State(arc.downcast::<T>().ok()?))
    }
}
