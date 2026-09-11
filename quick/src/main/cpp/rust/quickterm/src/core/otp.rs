//! OTP code generation shared with SSH auto-fill (migrated from `cmd/otp.rs`).
//!
//! The `#[tauri::command]` wrappers live in the bridge layer; this module keeps
//! the reusable business logic used by `core::ssh::auth`.

use serde::Serialize;

use crate::bridge::AppHandle;
use crate::config::{self, OtpEntry};
use crate::error::{AppError, AppResult};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OtpCodeResult {
    pub code: String,
    pub remaining_seconds: u64,
}

pub struct TotpCodeResult {
    pub code: String,
    pub remaining_seconds: u64,
    pub time_step: u64,
    pub period: u64,
}

/// Generates an OTP code from a stored entry (TOTP or HOTP).
pub fn generate_otp_for_entry(app: &AppHandle, id: &str) -> AppResult<OtpCodeResult> {
    let entry = config::load_otp_entry_by_id(app, id)?;
    let secret_str = entry
        .secret
        .as_deref()
        .ok_or_else(|| AppError::Config("OTP entry has no secret".to_string()))?;

    let alg = match entry.algorithm.as_str() {
        "SHA256" => quickterm_otp::Algorithm::SHA256,
        "SHA512" => quickterm_otp::Algorithm::SHA512,
        _ => quickterm_otp::Algorithm::SHA1,
    };

    let secret = quickterm_otp::Secret::from_base32(secret_str)
        .map_err(|e| AppError::Config(format!("Invalid base32 secret: {e:?}")))?;

    match entry.otp_type.as_str() {
        "hotp" => {
            let mut hotp = quickterm_otp::Hotp::new(
                alg,
                entry.issuer.clone(),
                entry.username.clone(),
                entry.digits,
                entry.counter,
                secret,
            );
            let raw = hotp.generate();
            let code = format!("{:0>width$}", raw, width = entry.digits as usize);

            // Increment the counter and persist
            let mut cfg = config::load_otp_entries(app)?;
            if let Some(e) = cfg.entries.iter_mut().find(|e| e.id == id) {
                e.counter += 1;
            }
            config::save_otp_entries(app, &cfg)?;

            Ok(OtpCodeResult {
                code,
                remaining_seconds: 0,
            })
        }
        _ => {
            let now = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .expect("system clock before UNIX epoch")
                .as_secs();
            let result = generate_totp_code(&entry, secret, alg, now);
            Ok(OtpCodeResult {
                code: result.code,
                remaining_seconds: result.remaining_seconds,
            })
        }
    }
}

/// Generates a TOTP code for a stored entry at an explicit timestamp.
/// Returns `None` when the entry is not TOTP.
pub fn generate_totp_code_for_entry_at(
    app: &AppHandle,
    id: &str,
    now: u64,
) -> AppResult<Option<TotpCodeResult>> {
    let entry = config::load_otp_entry_by_id(app, id)?;
    if entry.otp_type.as_str() != "totp" {
        return Ok(None);
    }

    let secret_str = entry
        .secret
        .as_deref()
        .ok_or_else(|| AppError::Config("OTP entry has no secret".to_string()))?;

    let alg = match entry.algorithm.as_str() {
        "SHA256" => quickterm_otp::Algorithm::SHA256,
        "SHA512" => quickterm_otp::Algorithm::SHA512,
        _ => quickterm_otp::Algorithm::SHA1,
    };

    let secret = quickterm_otp::Secret::from_base32(secret_str)
        .map_err(|e| AppError::Config(format!("Invalid base32 secret: {e:?}")))?;

    Ok(Some(generate_totp_code(&entry, secret, alg, now)))
}

fn generate_totp_code(
    entry: &OtpEntry,
    secret: quickterm_otp::Secret,
    alg: quickterm_otp::Algorithm,
    now: u64,
) -> TotpCodeResult {
    let period = if entry.period > 0 { entry.period } else { 30 };
    let totp = quickterm_otp::Totp::new(
        alg,
        entry.issuer.clone(),
        entry.username.clone(),
        entry.digits,
        period,
        secret,
    );
    let raw = totp.generate_at(now);
    let code = format!("{:0>width$}", raw, width = entry.digits as usize);

    TotpCodeResult {
        code,
        remaining_seconds: period - (now % period),
        time_step: now / period,
        period,
    }
}
