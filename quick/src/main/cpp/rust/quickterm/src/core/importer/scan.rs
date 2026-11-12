// 导入扫描：把用户交进来的临时目录解析成 ArkTS 可消费的会话行。
//
// **只解析，不落盘。** 鸿蒙侧会话列表的真实来源是 ArkTS 的 `model/SessionStore.ets`
// （Preferences `quickterm`，敏感字段加密），Rust 侧的 redb 连接表今天没有任何代码读，
// 所以这里把结果原样交回 ArkTS，由它合并进 SessionStore —— 早先那套
// `import_sessions()` 直接写 redb 并 emit 事件的做法，导完界面上什么都不会出现。
//
// 目录形状由调用方（ArkTS）铺好，本模块按 `kind` 分派：
// - 单文件来源：临时目录根下就是那个文件（Xshell 的 .xts 是 ZIP，自己开）
// - FinalShell：临时目录根下平铺 `conn` 目录里的 `*.json`
// - WindTerm：`user.config` 在根、`*.sessions` 在 `sessions/` 子目录
//   （`parse_windterm` 要读 `path.parent().parent()/user.config`，布局错了就取不到主密码）

// 注意：本文件由 mod.rs 的 include! 并入 importer 模块，`AppError` / `AppResult` /
// `ConnectionType` / `Path` 等由 mod.rs 的 use 提供，这里再 use 一次会触发 E0252。
use serde::Serialize;
use std::path::PathBuf;

/// 一条可直接映射成 ArkTS `Session` 的导入行。
///
/// 字段刻意只保留 Session 存在的那些：解析器内部产出的 `ImportedSession` /
/// `PreparedJsonImport` 会带着 `ConnectionType` 全量配置（X11、录音、编码等），
/// 那些在 OHOS 侧没有对应物，交过去只会让 ArkTS 增加一堆无用分支。
#[derive(Debug, Clone, Serialize)]
pub struct ImportedRow {
    pub name: String,
    pub proto: String,
    pub host: String,
    pub port: u16,
    pub user: String,
    pub auth: String,
    pub group: String,
    pub note: String,
}

#[derive(Debug, Default, Serialize)]
pub struct ImportScan {
    pub sessions: Vec<ImportedRow>,
    pub warnings: Vec<String>,
    pub skipped: usize,
    /// 失败原因。走 JSON 字段而不是返回 null：前台要能显示「主密码不对」这种具体原因。
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

impl ImportScan {
    fn fail(message: String) -> Self {
        Self {
            error: Some(message),
            ..Self::default()
        }
    }

    fn warn(&mut self, message: String) {
        self.warnings.push(message);
    }
}

/// 解析入口。`kind` 取值见 `SOURCE_KINDS`，未知来源直接报错而不是猜。
pub fn scan(dir: &str, kind: &str, master_password: Option<&str>) -> ImportScan {
    match scan_inner(dir, kind, master_password) {
        Ok(result) => result,
        Err(err) => ImportScan::fail(err.to_string()),
    }
}

fn scan_inner(dir: &str, kind: &str, master_password: Option<&str>) -> AppResult<ImportScan> {
    let root = Path::new(dir);
    if !root.is_dir() {
        return Err(AppError::Config(format!("导入暂存目录不存在：{dir}")));
    }

    let mut result = ImportScan::default();
    let imported = match kind {
        "xshell" => {
            let file = pick_single(root, ".xts", &mut result)?;
            parse_xshell(&file)?
        }
        "mobaxterm" => {
            let file = pick_single(root, ".mxtsessions", &mut result)?;
            parse_mobaxterm(&file)?
        }
        "securecrt" => {
            let file = pick_single(root, ".xml", &mut result)?;
            parse_securecrt(&file)?
        }
        "finalshell" => parse_finalshell(dir)?,
        "windterm" => {
            let file = pick_windterm_sessions(root, &mut result)?;
            let prepared = parse_windterm(&file, master_password)?;
            let rows = rows_from_prepared(prepared, &mut result)?;
            result.sessions = rows;
            return Ok(result);
        }
        "electerm" => {
            let file = pick_single(root, ".json", &mut result)?;
            let content = read_text(&file)?;
            let prepared = parse_electerm_json_content(&content)?;
            let rows = rows_from_prepared(prepared, &mut result)?;
            result.sessions = rows;
            return Ok(result);
        }
        other => {
            return Err(AppError::Config(format!(
                "不支持的导入来源：{other}（可选 xshell / mobaxterm / securecrt / windterm / finalshell / electerm）"
            )));
        }
    };

    result.sessions = imported.into_iter().map(row_from_imported).collect();
    Ok(result)
}

/// 临时目录里找出唯一的那种文件。多个候选时按文件名排序取第一个并给出警告 ——
/// 用户多选了多个文件时，静默只导第一个比报错更糟，但也比全部混着解析安全。
fn pick_single(root: &Path, suffix: &str, result: &mut ImportScan) -> AppResult<String> {
    let mut candidates: Vec<PathBuf> = std::fs::read_dir(root)
        .map_err(|e| AppError::Config(format!("读取导入暂存目录失败：{e}")))?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| {
            path.is_file()
                && path
                    .to_string_lossy()
                    .to_lowercase()
                    .ends_with(&suffix.to_lowercase())
        })
        .collect();
    candidates.sort();

    match candidates.len() {
        0 => Err(AppError::Config(format!(
            "没有找到 {suffix} 文件，请确认选择的来源与文件类型一致"
        ))),
        1 => Ok(candidates[0].to_string_lossy().into_owned()),
        _ => {
            result.warn(format!(
                "选中了 {} 个 {suffix} 文件，本次只导入 {}",
                candidates.len(),
                candidates[0].file_name().unwrap_or_default().to_string_lossy()
            ));
            Ok(candidates[0].to_string_lossy().into_owned())
        }
    }
}

/// WindTerm 的 .sessions 可能在根（用户多选了文件）也可能在 `sessions/`（选了整个
/// userdata 目录）。两种都认，优先 `sessions/`。
fn pick_windterm_sessions(root: &Path, result: &mut ImportScan) -> AppResult<String> {
    let nested = root.join("sessions");
    let search_root = if nested.is_dir() { nested } else { root.to_path_buf() };
    pick_single(&search_root, ".sessions", result)
}

fn read_text(path: &str) -> AppResult<String> {
    std::fs::read_to_string(path)
        .map_err(|e| AppError::Config(format!("无法读取 {}：{e}", file_label(path))))
}

fn file_label(path: &str) -> String {
    Path::new(path)
        .file_name()
        .map(|name| name.to_string_lossy().into_owned())
        .unwrap_or_else(|| path.to_string())
}

fn row_from_imported(session: ImportedSession) -> ImportedRow {
    ImportedRow {
        name: session.name,
        proto: "ssh".to_string(),
        host: session.host,
        port: session.port,
        user: session.username,
        auth: session.auth_type,
        group: session
            .group_path
            .map(|path| path.join("/"))
            .unwrap_or_default(),
        note: session.description.unwrap_or_default(),
    }
}

/// JSON 系来源（WindTerm / Electerm）产出的是 `PreparedJsonImport`，里面的连接带完整
/// `ConnectionType`。只保留 ArkTS Session 认得的四种协议，其余（RDP/VNC/本机终端）
/// 计入 skipped 并留一条警告 —— 导入面板上「跳过 N 条」必须能解释清楚。
fn rows_from_prepared(
    prepared: PreparedJsonImport,
    result: &mut ImportScan,
) -> AppResult<Vec<ImportedRow>> {
    let mut rows = Vec::with_capacity(prepared.connections.len());
    for connection in prepared.connections {
        let name = connection.name;
        let group = connection
            .group_path
            .map(|path| path.join("/"))
            .unwrap_or_default();
        let note = connection.description.unwrap_or_default();
        let auth = connection
            .auth
            .map(|auth| auth.mode)
            .unwrap_or_else(|| "password".to_string());

        // 先只取「协议 + 地址 + 用户」，拼行的活放到 match 之后：
        // `name` 要 move 进 ImportedRow，在某个分支里提前 move 会让「跳过」分支
        // 变成 borrow-after-move（编译器不会跨分支做相关性推断）。
        let (proto, host, port, user) = match connection.config {
            ConnectionType::Ssh {
                host, port, username, ..
            } => ("ssh", host, port, username),
            ConnectionType::Telnet {
                host, port, username, ..
            } => ("telnet", host, port, username),
            ConnectionType::Serial { port_name, .. } => ("serial", port_name, 0, String::new()),
            _ => {
                result.skipped += 1;
                result.warn(format!("跳过「{name}」：该协议鸿蒙侧暂不支持"));
                continue;
            }
        };

        rows.push(ImportedRow {
            name,
            proto: proto.to_string(),
            host,
            port,
            user,
            auth,
            group,
            note,
        });
    }
    Ok(rows)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "qt-import-scan-{name}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or_default()
        ));
        std::fs::create_dir_all(&dir).expect("create temp dir");
        dir
    }

    #[test]
    fn unknown_kind_reports_the_supported_sources() {
        let dir = temp_dir("unknown-kind");
        let result = scan(dir.to_str().unwrap(), "termius", None);
        let error = result.error.unwrap_or_default();
        assert!(error.contains("termius"), "unexpected error: {error}");
        assert!(error.contains("xshell"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn missing_suffix_names_the_expected_extension() {
        let dir = temp_dir("missing-suffix");
        let result = scan(dir.to_str().unwrap(), "xshell", None);
        let error = result.error.unwrap_or_default();
        assert!(error.contains(".xts"), "unexpected error: {error}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn multiple_candidates_import_the_first_and_warn() {
        let dir = temp_dir("multi");
        std::fs::write(dir.join("b.mxtsessions"), "").unwrap();
        std::fs::write(dir.join("a.mxtsessions"), "").unwrap();
        let result = scan(dir.to_str().unwrap(), "mobaxterm", None);
        assert!(result.error.is_none());
        assert_eq!(result.warnings.len(), 1);
        assert!(result.warnings[0].contains("a.mxtsessions"), "{:?}", result.warnings);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn windterm_sessions_are_looked_up_in_the_sessions_subdirectory() {
        let dir = temp_dir("windterm-layout");
        std::fs::create_dir_all(dir.join("sessions")).unwrap();
        std::fs::write(
            dir.join("sessions").join("default.sessions"),
            r#"{"sessions":[]}"#,
        )
        .unwrap();
        // user.config 缺失时解析器不报错、只是拿不到主密码（返回 None crypto），
        // 这里只验证「在 sessions/ 子目录里找到了文件」
        let result = scan(dir.to_str().unwrap(), "windterm", None);
        let missing = result.error.unwrap_or_default();
        assert!(!missing.contains(".sessions"), "未在子目录找到文件: {missing}");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
