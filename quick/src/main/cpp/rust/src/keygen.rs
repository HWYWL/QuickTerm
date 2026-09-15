//! keygen.rs — SSH 密钥对生成与私钥解析（OpenSSH 格式）。
//!
//! 与 credential.rs 的分工：credential 负责"把已有的敏感文本加密落盘"，
//! 这里负责"从零造出一对密钥"以及"从私钥反推公钥/指纹"。
//!
//! 输出的私钥是标准 OpenSSH 文本格式，与 ssh.rs 里
//! `russh_keys::decode_secret_key` 的加载路径完全一致，生成后即可直接用于连接。
//! 口令保护走 OpenSSH 标准的 bcrypt-pbkdf + aes256-ctr（ssh-key 的 encryption 特性）。
//!
//! 跨语言约定：所有函数返回 JSON 字符串（C 字符串，调用方用 qcore_ssh_key_free 释放），
//! 失败时返回 `{"ok":false,"error":"..."}` 而不是 null —— 让 ArkTS 侧能拿到具体原因
//! （口令错、格式不支持），而不是只能提示一句"失败"。
//!
//! 为什么不用 serde：quickcore 这个 crate 没有引入 serde（只有 quickterm 有），
//! 为几个字段拉一棵依赖树不划算，这里手工拼 JSON 并做转义。

use std::ffi::{CStr, CString, c_char};

use rand::rngs::OsRng;
use ssh_key::{Algorithm, HashAlg, LineEnding, PrivateKey};

/// 读取 C 字符串；空指针视作"未提供"（空串）。
fn read_cstr(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

/// JSON 字符串值转义。私钥是多行 PEM，换行必须转成 `\n`，
/// 否则 JSON.parse 会直接失败（裸换行在 JSON 字符串里非法）。
fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 8);
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

fn err_json(msg: &str) -> String {
    format!("{{\"ok\":false,\"error\":\"{}\"}}", json_escape(msg))
}

/// 成功结果：`private_key` 传空串表示本次不返回私钥（inspect 场景）。
fn ok_json(public_key: &str, private_key: &str, fingerprint: &str, encrypted: bool) -> String {
    format!(
        "{{\"ok\":true,\"public_key\":\"{}\",\"private_key\":\"{}\",\
         \"fingerprint\":\"{}\",\"encrypted\":{},\"error\":\"\"}}",
        json_escape(public_key),
        json_escape(private_key),
        json_escape(fingerprint),
        if encrypted { "true" } else { "false" },
    )
}

fn into_cstr(s: String) -> *mut c_char {
    CString::new(s)
        .map(|c| c.into_raw())
        .unwrap_or(std::ptr::null_mut())
}

/// 公钥文本 + SHA256 指纹。两者都从 public_key 派生，
/// 私钥无论是加密态还是明文态都能算（加密只改私钥那部分编码）。
fn describe(key: &PrivateKey) -> Result<(String, String), String> {
    let public_openssh = key
        .public_key()
        .to_openssh()
        .map_err(|e| format!("导出公钥失败: {e}"))?;
    let fingerprint = key.public_key().fingerprint(HashAlg::Sha256).to_string();
    Ok((public_openssh, fingerprint))
}

/// 生成一对密钥：`qcore_ssh_key_generate(comment, passphrase)`。
///
/// - `comment`：追加到公钥尾部的备注（通常是 user@host），可为空。
/// - `passphrase`：非空时用 OpenSSH 标准方式加密私钥；空串表示不加密。
///
/// 固定 ed25519：纯 Rust 实现、无外部算法库依赖，OpenSSH 6.5+ 默认支持，
/// 兼容性最好；RSA 生成慢且体积大，暂不提供。
///
/// 返回 JSON，含 `private_key`（OpenSSH 文本）/ `public_key` / `fingerprint`。
#[no_mangle]
pub extern "C" fn qcore_ssh_key_generate(
    comment: *const c_char,
    passphrase: *const c_char,
) -> *mut c_char {
    let comment = read_cstr(comment);
    let passphrase = read_cstr(passphrase);

    let mut key = match PrivateKey::random(&mut OsRng, Algorithm::Ed25519) {
        Ok(k) => k,
        Err(e) => return into_cstr(err_json(&format!("生成密钥失败: {e}"))),
    };
    if !comment.is_empty() {
        key.set_comment(comment);
    }

    let (public_openssh, fingerprint) = match describe(&key) {
        Ok(v) => v,
        Err(e) => return into_cstr(err_json(&e)),
    };

    // encrypt 不修改原对象，而是返回加密后的新对象
    if !passphrase.is_empty() {
        key = match key.encrypt(&mut OsRng, passphrase.as_bytes()) {
            Ok(k) => k,
            Err(e) => return into_cstr(err_json(&format!("加密私钥失败: {e}"))),
        };
    }

    let private_openssh = match key.to_openssh(LineEnding::LF) {
        Ok(s) => s.to_string(),
        Err(e) => return into_cstr(err_json(&format!("导出私钥失败: {e}"))),
    };

    into_cstr(ok_json(
        &public_openssh,
        &private_openssh,
        &fingerprint,
        !passphrase.is_empty(),
    ))
}

/// 解析私钥：`qcore_ssh_key_inspect(private_key, passphrase)`。
///
/// 用途：导入既有私钥后立刻算出公钥与指纹（否则界面上只能显示一串路径），
/// 以及"把公钥装到服务器"时取公钥文本。
///
/// 私钥明文不回传：它已经以密文形式存在沙箱里，再传一遍只是多一份内存副本。
///
/// `from_openssh` 对加密私钥同样能解析成功（只是标记为 encrypted），
/// 所以口令校验必须放在 `is_encrypted()` 之后，而不是靠解析失败来区分。
#[no_mangle]
pub extern "C" fn qcore_ssh_key_inspect(
    private_key: *const c_char,
    passphrase: *const c_char,
) -> *mut c_char {
    let pem = read_cstr(private_key);
    let passphrase = read_cstr(passphrase);
    if pem.trim().is_empty() {
        return into_cstr(err_json("私钥内容为空"));
    }

    let key = match PrivateKey::from_openssh(&pem) {
        Ok(k) => k,
        Err(e) => return into_cstr(err_json(&format!("私钥格式无法识别: {e}"))),
    };

    let encrypted = key.is_encrypted();
    let key = if encrypted {
        if passphrase.is_empty() {
            return into_cstr(err_json("私钥已加密，需要提供口令"));
        }
        match key.decrypt(passphrase.as_bytes()) {
            Ok(k) => k,
            Err(e) => return into_cstr(err_json(&format!("口令错误或私钥损坏: {e}"))),
        }
    } else {
        key
    };

    match describe(&key) {
        Ok((public_openssh, fingerprint)) => into_cstr(ok_json(
            &public_openssh,
            "",
            &fingerprint,
            encrypted,
        )),
        Err(e) => into_cstr(err_json(&e)),
    }
}

/// 释放 generate / inspect 返回的字符串。
#[no_mangle]
pub extern "C" fn qcore_ssh_key_free(s: *mut c_char) {
    if s.is_null() {
        return;
    }
    unsafe { drop(CString::from_raw(s)) };
}

/// ssh.rs 里 `qcore_log` 引用的是 OpenHarmony NDK 的 hilog 符号，开发机上并不存在。
/// 这里只为测试二进制补一个空实现，好让单元测试能在本机链接并运行；
/// 真机构建不受影响（`cfg(test)` 不参与）。
#[cfg(test)]
#[no_mangle]
extern "C" fn OH_LOG_PrintMsg(
    _typ: i32,
    _level: i32,
    _domain: u32,
    _tag: *const c_char,
    _message: *const c_char,
) -> i32 {
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 调 FFI 入口而不是内部函数：跨语言边界才是真正要保证的那一层。
    fn call_generate(comment: &str, passphrase: &str) -> String {
        let c = CString::new(comment).unwrap();
        let p = CString::new(passphrase).unwrap();
        let out = qcore_ssh_key_generate(c.as_ptr(), p.as_ptr());
        take(out)
    }

    fn call_inspect(pem: &str, passphrase: &str) -> String {
        let k = CString::new(pem).unwrap();
        let p = CString::new(passphrase).unwrap();
        let out = qcore_ssh_key_inspect(k.as_ptr(), p.as_ptr());
        take(out)
    }

    fn take(out: *mut c_char) -> String {
        assert!(!out.is_null(), "返回了空指针");
        let s = unsafe { CStr::from_ptr(out) }.to_string_lossy().into_owned();
        qcore_ssh_key_free(out);
        s
    }

    /// 取一级字符串字段。值里不会出现裸引号（私钥的换行已被转义），够用。
    fn field(json: &str, key: &str) -> String {
        let pat = format!("\"{key}\":\"");
        let start = json
            .find(&pat)
            .unwrap_or_else(|| panic!("缺少字段 {key}: {json}"))
            + pat.len();
        let rest = &json[start..];
        let end = rest.find('"').expect("字段未闭合");
        rest[..end].replace("\\n", "\n")
    }

    #[test]
    fn generate_yields_valid_openssh_pair() {
        let json = call_generate("tester@host", "");
        assert!(json.contains("\"ok\":true"), "{json}");

        let public = field(&json, "public_key");
        assert!(public.starts_with("ssh-ed25519 "), "{public}");
        assert!(public.ends_with("tester@host"), "comment 丢失: {public}");

        let fingerprint = field(&json, "fingerprint");
        assert!(fingerprint.starts_with("SHA256:"), "{fingerprint}");

        let private = field(&json, "private_key");
        assert!(private.contains("BEGIN OPENSSH PRIVATE KEY"), "{private}");
        assert!(private.trim_end().ends_with("END OPENSSH PRIVATE KEY-----"));
        assert!(json.contains("\"encrypted\":false"));
    }

    #[test]
    fn inspect_matches_generated_public_key() {
        let gen = call_generate("tester@host", "");
        let insp = call_inspect(&field(&gen, "private_key"), "");

        assert!(insp.contains("\"ok\":true"), "{insp}");
        assert_eq!(field(&insp, "public_key"), field(&gen, "public_key"));
        assert_eq!(field(&insp, "fingerprint"), field(&gen, "fingerprint"));
    }

    /// 关键回归点：加密私钥必须靠 is_encrypted 分流，
    /// 且只有给对口令才能算出公钥——这正是连接时走的那条路。
    #[test]
    fn passphrase_protected_key_roundtrip() {
        let gen = call_generate("tester@host", "s3cret");
        assert!(gen.contains("\"encrypted\":true"), "{gen}");
        let pem = field(&gen, "private_key");

        let no_pass = call_inspect(&pem, "");
        assert!(no_pass.contains("\"ok\":false"), "{no_pass}");
        assert!(no_pass.contains("口令"), "{no_pass}");

        let wrong = call_inspect(&pem, "wrong");
        assert!(wrong.contains("\"ok\":false"), "{wrong}");

        let right = call_inspect(&pem, "s3cret");
        assert!(right.contains("\"ok\":true"), "{right}");
        assert_eq!(field(&right, "public_key"), field(&gen, "public_key"));
        assert!(right.contains("\"encrypted\":true"));
    }

    #[test]
    fn garbage_key_reports_error_instead_of_panicking() {
        assert!(call_inspect("not a key", "").contains("\"ok\":false"));
        assert!(call_inspect("", "").contains("\"ok\":false"));
        assert!(call_generate("", "").contains("\"ok\":true"));
    }
}
