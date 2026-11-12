//! 第三方终端工具的会话导入。
//!
//! 支持的来源：Xshell (.xts)、MobaXterm (.mxtsessions)、WindTerm (.sessions)、
//! SecureCRT (.xml)、FinalShell `conn` 目录、Electerm 书签 JSON。
//!
//! 边界：本模块**只解析**，把结果交回 ArkTS 合并进 `SessionStore`（见 `scan.rs` 顶部注释）。
//! 各解析器保持「吃路径」的形态不变，路径由 ArkTS 铺好的临时目录提供。

use crate::config::{self, AiExecutionProfile, ConnectionAuth, ConnectionType};
use crate::error::{AppError, AppResult};
#[cfg(not(test))]
use crate::utils::crypto;
use serde::Deserialize;
use std::collections::HashMap;
use std::io::Read;
use std::path::Path;

#[cfg(not(test))]
fn encrypt_import_secret(plaintext: &str) -> AppResult<String> {
    crypto::encrypt(plaintext)
}

#[cfg(test)]
fn encrypt_import_secret(plaintext: &str) -> AppResult<String> {
    Ok(format!("test-encrypted:{plaintext}"))
}

include!("types.rs");
include!("text.rs");
include!("common.rs");
include!("xshell.rs");
include!("mobaxterm.rs");
include!("windterm.rs");
include!("securecrt.rs");
include!("finalshell.rs");
include!("quickterm_json.rs");
include!("electerm.rs");
// `termius.rs` is dropped: it depends on `keyring` (OS keychain), `rusty_leveldb`
// and `crypto_secretbox`, none of which are available on HarmonyOS.
include!("scan.rs");
include!("tests.rs");
