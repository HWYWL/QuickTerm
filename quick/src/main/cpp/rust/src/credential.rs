//! credential.rs — 敏感字段 AES-256-GCM 加密存储。
//!
//! 主密钥（32B）在首次初始化时用系统熵源随机生成，持久化到应用私有目录
//! `{key_dir}/.credkey`（OHOS 应用沙箱隔离，其他应用不可读，Unix 下权限 0600），
//! 进程内缓存于 OnceLock。对外暴露 encrypt/decrypt 纯函数，前端把密码/私钥口令等
//! 敏感字段加密后再写入 Preferences，替代明文直存（对齐 nyaterm 的敏感字段
//! AES-GCM 加密落盘）。
//!
//! 密文格式：hex(nonce[12B] || ciphertext+tag[GCM]）。

use std::ffi::{CStr, CString, c_char};
use std::fs;
use std::path::Path;
use std::sync::OnceLock;

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Nonce};
use rand::rngs::OsRng;
use rand::RngCore;

const KEY_FILE: &str = ".credkey";
const NONCE_LEN: usize = 12;
const TAG_LEN: usize = 16;
const KEY_LEN: usize = 32;

type AesKey = [u8; KEY_LEN];

static MASTER_KEY: OnceLock<AesKey> = OnceLock::new();

fn master_key() -> Option<&'static AesKey> {
    MASTER_KEY.get()
}

/// 初始化主密钥：从 `{key_dir}/.credkey` 加载，不存在则生成并写入。幂等。
/// 返回 0 成功；-1 参数非法；-2 加载/生成/写文件失败。
#[no_mangle]
pub extern "C" fn credential_init(key_dir: *const u8) -> i32 {
    if key_dir.is_null() {
        return -1;
    }
    let dir = match unsafe { CStr::from_ptr(key_dir as *const c_char) }.to_str() {
        Ok(s) => s,
        Err(_) => return -1,
    };
    if MASTER_KEY.get().is_some() {
        return 0;
    }
    match load_or_create_key(dir) {
        Ok(key) => {
            let _ = MASTER_KEY.set(key);
            0
        }
        Err(_) => -2,
    }
}

fn load_or_create_key(dir: &str) -> anyhow::Result<AesKey> {
    let path = Path::new(dir).join(KEY_FILE);
    if path.exists() {
        let raw = fs::read_to_string(&path)?;
        let bytes = hex::decode(raw.trim())?;
        if bytes.len() != KEY_LEN {
            anyhow::bail!("bad key length {}", bytes.len());
        }
        let mut k = [0u8; KEY_LEN];
        k.copy_from_slice(&bytes);
        return Ok(k);
    }

    let mut k = [0u8; KEY_LEN];
    OsRng.fill_bytes(&mut k);
    fs::create_dir_all(dir)?;
    fs::write(&path, hex::encode(k))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&path, fs::Permissions::from_mode(0o600));
    }
    Ok(k)
}

fn encrypt(plaintext: &[u8]) -> anyhow::Result<Vec<u8>> {
    let key = master_key().ok_or_else(|| anyhow::anyhow!("credential not initialized"))?;
    let cipher = Aes256Gcm::new_from_slice(key)?;
    let mut nonce_bytes = [0u8; NONCE_LEN];
    OsRng.fill_bytes(&mut nonce_bytes);
    let nonce = Nonce::from_slice(&nonce_bytes);
    let ct = cipher.encrypt(nonce, plaintext).map_err(|e| anyhow::anyhow!("encrypt: {e}"))?;
    let mut out = Vec::with_capacity(NONCE_LEN + ct.len());
    out.extend_from_slice(&nonce_bytes);
    out.extend_from_slice(&ct);
    Ok(hex::encode(out).into_bytes())
}

fn decrypt(hex_ct: &str) -> anyhow::Result<Vec<u8>> {
    let key = master_key().ok_or_else(|| anyhow::anyhow!("credential not initialized"))?;
    let raw = hex::decode(hex_ct.trim())?;
    if raw.len() < NONCE_LEN + TAG_LEN {
        anyhow::bail!("ciphertext too short");
    }
    let cipher = Aes256Gcm::new_from_slice(key)?;
    let (nonce_bytes, ct) = raw.split_at(NONCE_LEN);
    let nonce = Nonce::from_slice(nonce_bytes);
    Ok(cipher.decrypt(nonce, ct.as_ref()).map_err(|e| anyhow::anyhow!("decrypt: {e}"))?)
}

fn into_cstr(r: anyhow::Result<Vec<u8>>) -> *mut c_char {
    match r {
        Ok(bytes) => CString::new(bytes).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut()),
        Err(_) => std::ptr::null_mut(),
    }
}

/// 加密明文，返回 hex 密文（C 字符串，调用方用 credential_free 释放）。
/// 未初始化 / 参数为空 / 失败均返回 null。
#[no_mangle]
pub extern "C" fn credential_encrypt(plaintext: *const u8) -> *mut c_char {
    if plaintext.is_null() {
        return std::ptr::null_mut();
    }
    let bytes = unsafe { CStr::from_ptr(plaintext as *const c_char) }.to_bytes();
    into_cstr(encrypt(bytes))
}

/// 解密 hex 密文，返回明文（C 字符串，调用方用 credential_free 释放）。
#[no_mangle]
pub extern "C" fn credential_decrypt(ciphertext: *const u8) -> *mut c_char {
    if ciphertext.is_null() {
        return std::ptr::null_mut();
    }
    let s = match unsafe { CStr::from_ptr(ciphertext as *const c_char) }.to_str() {
        Ok(s) => s,
        Err(_) => return std::ptr::null_mut(),
    };
    into_cstr(decrypt(s))
}

/// 释放 encrypt/decrypt 返回的字符串。
#[no_mangle]
pub extern "C" fn credential_free(s: *mut c_char) {
    if s.is_null() {
        return;
    }
    unsafe { drop(CString::from_raw(s)) };
}
