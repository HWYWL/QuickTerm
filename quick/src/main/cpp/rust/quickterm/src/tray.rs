//! Tray integration stub.
//!
//! QuickTerm refreshes its system-tray badge when sessions change. HarmonyOS has
//! no system tray, so this is a no-op. The `AppHandle` parameter is ignored.

pub fn schedule_refresh(_app: &crate::bridge::AppHandle) {}
