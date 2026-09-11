# NyaTerm → QuickTerm(HarmonyOS) 文件级迁移映射表

> 源：`E:\GitHub\nyaterm\src-tauri`（edition 2024，Tauri 2 + React）
> 目标：`quick/src/main/cpp/rust/nyaterm`（edition 2024，Tauri-free，NAPI + TSFN 桥接）
> 状态图例：
> - ✅ **已迁移**：代码已复制并改造，`cargo check` 通过
> - 🔧 **需改造**：需剥离 Tauri / 重写桥接层
> - ⏸ **后置**：依赖重依赖（reqwest/genai/opendal/zip…），里程碑 6 处理
> - ⛔ **砍掉**：鸿蒙不支持 / 桌面专属
> - 📦 **vendor**：定制品，必须整体迁移

---

## 一、总体概览

| 层 | 源文件数 | 已迁移 | 需改造 | 后置 | 砍掉 |
|---|---|---|---|---|---|
| 顶层模块 | 17 | 6 | 2 | 0 | 9 |
| `config/` | 25 | 25 | 0 | 0 | 0 |
| `storage/` | 13 | 13 | 0 | 0 | 0 |
| `core/` | 183 | 79 | 3 | 6 模块 | 6 模块 |
| `cmd/` | 32 | 0 | 32(NAPI) | 0 | 0 |
| `crates/` | 3 | 1 | 0 | 0 | 2 |
| `vendor/` | 11 | 3 | 0 | 0 | 8 |

**核心结论**：`config`/`storage`/`utils`/`error` 几乎零成本迁移（`AppHandle` 是假耦合，0 次真实 `app.path()` 调用）；`core` 的 SSH 闭环需迁移定制的 `vendor/russh 0.62`；`ai`/`cloud_sync`/`importer` 等因重依赖后置。

---

## 二、顶层模块（`src-tauri/src/`）

| 文件 | 状态 | 处理方式 |
|---|---|---|
| `error.rs` | ✅ 已迁移 | `russh::keys::Error`（vendor 0.62 路径）；`AppError` + `CloudSyncError` + `AppResult` |
| `observability.rs` | 🔧 部分迁移 | `StructuredLog`/`StructuredLogLevel`/`log_event`/`log_rate_limited` 已迁移（tracing 宏保留）；`init_tracing`（文件 appender）、`export_diagnostics`（zip）后置 |
| `runtime.rs` | ✅ 已迁移 | `AppRuntime` 路径解析 → 全局 `OnceLock` 路径注入 + 全局 tokio runtime（`spawn`/`block_on`） |
| `tray.rs` | ✅ 已迁移 | `schedule_refresh` → 空操作 stub（鸿蒙无托盘） |
| `utils/crypto.rs` | ✅ 已迁移 | AES-256-GCM 主密钥；`dirs::home_dir` → `runtime::config_dir()` |
| `utils/fuzzy.rs` | ✅ 已迁移 | 原样（nucleo-matcher） |
| `utils/url.rs` | ✅ 已迁移 | `reqwest::Url` → `url::Url` |
| `utils/process.rs` | ✅ 已迁移 | 原样（鸿蒙走 `not(windows)` 空分支） |
| `utils/fonts.rs` | ✅ 已迁移 | 去 font-kit 版：保留字体常量 + 默认栈归一化，系统字体枚举交 ArkTS |
| `app.rs` | ⛔ 砍掉 | 窗口/菜单管理，鸿蒙无对应 |
| `external_open.rs` | ⛔ 砍掉 | 深链/外部打开 |
| `lib.rs` | 🔧 重写 | Tauri `Builder` → 新建 `nyaterm/src/lib.rs`（模块声明 + `manage()`/`set_emitter()` 入口） |
| `main.rs` | ⛔ 砍掉 | 桌面 main |
| `platform/`（3） | ⛔ 砍掉 | 窗口透明 / Windows 拖放 |
| `portable_updater.rs` | ⛔ 砍掉 | 便携更新 |
| `window_state.rs` | ⛔ 砍掉 | 窗口状态持久化 |

---

## 三、`config/`（25 文件，全部 ✅）

> 关键发现：10 个文件 `use tauri::AppHandle`，但 `app.path()`/`app.state()` **0 次真实调用**，全部是 `let _ = app;` 或透传。持久化走 `storage`（redb）。迁移方式：`use tauri::AppHandle` → `use crate::bridge::AppHandle`（空结构体占位）。

| 文件 | 状态 | 说明 |
|---|---|---|
| `mod.rs` | ✅ | re-export 层 |
| `connection.rs` | ✅ | 连接模型 + load/save（依赖 `storage` + `uuid`） |
| `credential.rs` / `key.rs` / `password.rs` / `otp.rs` | ✅ | 凭据/私钥/密码/OTP 配置 |
| `settings/`（13） | ✅ | 设置模型；`appearance.rs` 依赖 `utils::fonts`（已迁移） |
| `cloud_sync.rs` / `tunnel.rs` / `proxy.rs` / `quick_command.rs` / `note.rs` / `ui.rs` | ✅ | 各实体配置 |

---

## 四、`storage/`（13 文件，全部 ✅）

| 文件 | 状态 | 说明 |
|---|---|---|
| `mod.rs` | ✅ | redb `Storage` + 全局 `STORAGE`；`dirs::home_dir` → `runtime::config_dir()` |
| `tables.rs` | ✅ | 表名常量 + `hmac`/`sha1` 依赖 |
| `history.rs` | ✅ | 命令历史（依赖 `core::history::HistoryEntry`） |
| `sessions.rs` / `credentials.rs` / `known_hosts.rs` / `master_key.rs` / `notes.rs` / `settings_impl.rs` / `util.rs` / `migration.rs` | ✅ | 各实体仓储 |
| `rdp_known_hosts.rs` | ✅ 保留(可砍) | RDP 已知主机（RDP 已砍，可后续删除） |

---

## 五、`core/`（183 文件）

### 5.1 SSH 闭环核心（✅ 已迁移）

| 模块 | 文件数 | 状态 | 关键改造 |
|---|---|---|---|
| `ssh/` | 11 | ✅ | `vendor/russh 0.62`（见 §七）；tauri 引用已批量替换为 `crate::bridge` |
| `session.rs` | 1 | ✅ | `OnceLock<tauri::AppHandle>` → `OnceLock<bridge::AppHandle>`；`Emitter`/`Manager` 替换 |
| `output.rs` | 1 | ✅ | `for_app()`（Tauri emit）→ `with_flow_sink()`；`async_runtime::spawn` → `runtime::spawn` |
| `sftp/` | 18 | ✅ | `state::<T>()`/`try_state::<T>()` 走 bridge 全局注册表 |
| `input.rs` / `remote_exec.rs` | 2 | ✅ | 纯逻辑 |
| `capture/` / `history/` / `recording/` / `zmodem/` | 若干 | ✅ | `zmodem` 依赖 `vendor/zmodem2` |
| `capabilities/` | 1/8 | ✅ 部分 | 仅保留 `recent_output.rs`（`RecentOutputStore`，session 依赖）；其余 7 个（catalog/policy/scope/sftp/terminal/output_store）依赖 `mcp`/`ai` 已砍 |
| `otp.rs` | 1 | ✅ 新增 | 从 `cmd/otp.rs` 提取的业务逻辑（`generate_otp_for_entry`/`generate_totp_code_for_entry_at`） |
| `ssh_config.rs` | 1 | 🔧 待改 | `whoami`/`dirs` 需替换为路径注入 |
| `terminal_session/` | 24 | 🔧 部分 | `telnet/` 保留；`local/`(PTY)、`serial/`(串口) 砍掉；`split_startup_passthrough` 暂用简化版 |

### 5.2 砍掉（⛔，鸿蒙不支持/桌面专属）

| 模块 | 文件数 | 原因 |
|---|---|---|
| `rdp.rs` + `rdp_keyboard_capture.rs` | 2 | RDP 协议（依赖 ironrdp） |
| `vnc.rs` | 1 | VNC 协议（依赖 vnc-rs） |
| `remote_desktop/` | 1 | RDP/VNC 父模块 |
| `mcp/` | 1 | 依赖 `cmd::app::AppLockState` + `app::main_windows`（反向耦合） |
| `terminal_session/local/` | — | 本地 PTY（依赖 portable-pty/libc forkpty） |
| `terminal_session/serial/` | — | 串口（依赖 serialport） |

### 5.3 后置（⏸，依赖重依赖，里程碑 6）

| 模块 | 文件数 | 阻塞依赖 |
|---|---|---|
| `ai/` | 13 | `genai`、`reqwest`（native-tls → 需 rustls）、`mcp` |
| `cloud_sync/` | 11 | `reqwest`、`opendal` |
| `importer/` | 14 | `keyring`（读系统钥匙串）、`rusty_leveldb`、`crypto_secretbox`、`quick_xml` |
| `monitoring/` | 11 | 资源监控（`RemoteStatsSampler`，ssh/io.rs 已摘除引用） |
| `network/` | 1 | `reqwest` |
| `translate/` | 1 | `reqwest` |
| `backup.rs` | 1 | `zip` |
| `portable_snapshot/` | 10 | `zip` |
| `quick_commands/` | 1 | 依赖 `cloud_sync` 通知 |
| `watcher/` | 1 | 基本可迁，但 `()` 未实现 `Display` 待修 |

---

## 六、`cmd/`（32 文件，🔧 全部重写为 NAPI）

> `#[tauri::command]` 无法在鸿蒙运行，需映射为 NAPI 导出函数（里程碑 7）。按功能分组：

| 分组 | cmd 文件 | NAPI 目标 |
|---|---|---|
| 会话 | `session.rs` | `create_ssh_session` → C ABI（已有 QuickTerm `createSession` 可对照） |
| SSH | `connection.rs`、`ssh_config.rs` | 连接配置 CRUD |
| SFTP | `sftp.rs` | 文件操作 |
| 本地文件 | `local_fs.rs` | 本地文件（部分可下沉 ArkTS） |
| 凭据/OTP | `credential.rs`、`otp.rs` | 凭据/OTP（`otp` 业务逻辑已提取到 `core::otp`） |
| 隧道/代理 | `tunnel.rs`、`proxy.rs` | 隧道/代理 |
| 设置 | `settings.rs` | 设置 CRUD |
| 日志/诊断 | `log.rs` | 日志上报（走 hilog） |
| 剪贴板 | `clipboard.rs` | → ArkTS `pasteboard`（Rust 不实现） |
| 统计/监控 | `stats.rs`、`gpu.rs`、`docker.rs`、`ascend_npu.rs` | 远程采集（依赖 monitoring，后置） |
| 笔记/翻译/导入 | `note.rs`、`translate.rs`、`importer.rs` | 后置 |
| 桌面专属 | `app.rs`、`macos_menu.rs`、`updater.rs`、`external_open.rs`、`process.rs`、`rdp.rs`、`vnc.rs`、`mcp.rs`、`backup.rs`、`cloud_sync.rs` | ⛔ 砍（对应后端已砍/后置） |

---

## 七、`crates/` + `vendor/`

### 7.1 本地 crates

| crate | 状态 | 说明 |
|---|---|---|
| `otp/`（nyaterm-otp） | ✅ 已迁移 | 纯算法，无依赖，edition 2024 |
| `nyaterm-mcp/` | ⛔ 砍 | MCP 客户端（依赖 mcp 后端） |
| `nyaterm-mcp-protocol/` | ⛔ 砍 | MCP 协议 |

### 7.2 vendor（关键）

| vendor | 版本 | 状态 | 说明 |
|---|---|---|---|
| `russh/` | **0.62.1** | ✅ 已迁移 | **必须整体迁移**：含 `AuthResult`/`KeepaliveMode`/`ChannelOpenHandle` 定制 API + ML-KEM 后量子（`MLKEM768X25519_SHA256`）+ 预发布依赖（curve25519-dalek 5.0-rc 等）。用 `ring` feature（非 aws-lc-rs，避免 C 编译） |
| `russh-sftp/` | 2.3.0 | ✅ 已迁移 | 独立 crate，无 russh 依赖 |
| `zmodem2/` | 0.5.0 | ✅ 已迁移 | ZMODEM 协议，独立 |
| `vnc-rs/` | — | ⛔ 砍 | VNC |
| `ironrdp-*`（3） | — | ⛔ 砍 | RDP + TLS |
| `picky/`、`sspi/` | — | ⛔ 砍 | Windows 认证 |
| `webview2-com-sys/`、`windows-core/` | — | ⛔ 砍 | Windows WebView |

---

## 八、依赖分类（`Cargo.toml` 级别）

### ✅ 直接复用（纯 Rust，鸿蒙可编译）
`serde`、`serde_json`、`thiserror`、`tokio`、`tokio-util`、`async-trait`、`futures-util`、`uuid`、`redb`、`nucleo-matcher`、`url`、`regex`、`lazy_static`、`time`、`notify`、`encoding_rs`、`smallvec`、`strip-ansi-escapes`、`x509-cert`、`http`、`urlencoding`、加密全家桶（`aes-gcm`/`aes`/`cbc`/`base64`/`sha1`/`sha2`/`sha3`/`pbkdf2`/`hmac`/`md-5`/`hex`/`zeroize`/`rand`）

### ⚠️ 需替换 / 后置
| 依赖 | 用途 | 处理 |
|---|---|---|
| `keyring` | 系统钥匙串 | 用 `utils::crypto`（AES-GCM 文件）替代 |
| `rusty_leveldb` | Termius 导入 | 后置（仅 importer 用） |
| `crypto_secretbox` | Termius 解密 | 后置 |
| `portable-pty` | 本地 PTY | 砍 |
| `serialport` | 串口 | 砍（ArkTS `@ohos.serial`） |
| `font-kit` | 系统字体 | 砍（ArkTS 字体 API） |
| `dirs`/`whoami` | 路径/用户名 | 路径注入 + ArkTS 传入 |
| `reqwest`/`genai`/`opendal` | AI/云同步 | 后置，且 native-tls → rustls（鸿蒙无系统 TLS） |
| `quick_xml`/`zip` | 导入/备份 | 后置 |

### ⛔ 砍掉
`tauri` 全家（`tauri`、`tauri-build`、`tauri-plugin-*`）、`ironrdp`、`vnc-rs`、`webview2-com`、`windows`/`windows-sys`、`window-vibrancy`、`arboard`（剪贴板）

---

## 九、当前进度与剩余待办

| 里程碑 | 内容 | 状态 |
|---|---|---|
| 1 | 骨架 + `error.rs` | ✅ 完成 |
| 2 | `utils`（crypto/fonts/fuzzy/process/url） | ✅ 完成 |
| 3 | `bridge`（AppHandle/EventEmitter/State）+ `runtime` + `config` | ✅ 完成 |
| 4 | `storage` + `crypto` | ✅ 完成 |
| 5 | core 核心（session/output/ssh/sftp） | 🔧 进行中（约 40+ 交叉依赖错误待收尾） |
| 6 | core 扩展（ai/cloud_sync/monitoring/importer/…） | ⏸ 待开始 |
| 7 | 桥接层（cmd→NAPI + C ABI + TSFN + CMake 交叉编译） | ⏸ 待开始 |

**里程碑 5 剩余收尾项**（当前编译错误）：
1. `ssh_config.rs` 的 `whoami`/`dirs` → 路径注入
2. `ssh/auth.rs` 的 `cloud_sync::notify_config_changed` → 摘除
3. `watcher/manager.rs` 的 `()` 未实现 `Display` → 修格式化
4. `sftp/mod.rs` / `ssh/mod.rs` 的 `mismatched types` → 逐处核对
