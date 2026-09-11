# 第三方组件声明

QuickTerm 的发行产物由三类第三方成分构成：**预编译二进制**、**迁移/移植代码**与
**源码依赖**。本文件逐项记录它们的来源、许可与必须履行的义务。

> 本文件是基于各上游仓库 LICENSE / NOTICE 文件与包元数据的**事实性梳理**，不构成法律意见。
> 涉及合规结论的重大判断，建议向上游作者确认或咨询律师。

---

## 一、本项目许可

QuickTerm 自身代码以 **Apache-2.0** 发布：

- 许可全文：根目录 [`LICENSE`](LICENSE)
- 版权：`Copyright 2026 QuickTerm contributors`
- 归属声明：根目录 [`NOTICE`](NOTICE)

---

## 二、随仓库分发的预编译二进制

以下静态库位于 `quick/libs/`，最终链接进 `libquick.so`。

### 2.1 FreeRDP / WinPR —— Apache-2.0

| 项目 | 说明 |
| --- | --- |
| 位置 | `quick/libs/freerdp-ohos/arm64-v8a`、`quick/libs/freerdp-ohos/x86_64` |
| 来源 | [RemoteDeskHarmonyOS](https://github.com/Mydstiny/RemoteDeskHarmonyOS) 的 `freerdp-ohos` 组件 |
| 上游 | [FreeRDP](https://github.com/FreeRDP/FreeRDP) 3.26.1 |
| 许可 | **Apache-2.0** |
| 链接方式 | 静态（`libfreerdp*.a`、`libwinpr*.a`） |

`arm64-v8a` 下的 21 个库文件与上游**逐文件 SHA256 完全一致**。

> **关于来源仓库的许可边界（重要）**：RemoteDeskHarmonyOS 项目整体为
> **AGPL-3.0-or-later**，但其自身 `THIRD_PARTY_NOTICES.md` 明确将 `freerdp-ohos`
> 组件（"public-base gitlink + `patches/freerdp-ohos/` 本地补丁序列"）声明为
> **Apache-2.0**。本仓库取用的正是该组件，**未取用**该项目任何 AGPL 代码，因此
> AGPL 不向本项目传导。相关补丁（IP 字面量省略 TLS SNI、有界双栈 TCP 竞速、
> 网关安全双栈路由、OHOS 线程终止修复）已随该组件一并纳入，同样适用 Apache-2.0。

义务：依 Apache-2.0 §4，保留版权与归属声明，不得移除许可声明；不要求本项目开源自有代码。

### 2.2 OpenSSL —— Apache-2.0

| 项目 | 说明 |
| --- | --- |
| 位置 | `quick/libs/openssl/install` |
| 上游 | [OpenSSL](https://github.com/openssl/openssl) 3.4.1 |
| 许可 | **Apache-2.0** |
| 用途 | FreeRDP 的 TLS / NLA 与主机锁摘要 |
| 链接方式 | 静态（`libssl.a`、`libcrypto.a`） |

义务同 Apache-2.0 §4。

### 2.3 FFmpeg —— LGPL-2.1-or-later ⚠️

| 项目 | 说明 |
| --- | --- |
| 位置 | `quick/libs/ffmpeg-ohos/arm64-v8a`、`quick/libs/ffmpeg-ohos/x86_64` |
| 上游 | [FFmpeg](https://github.com/FFmpeg/FFmpeg) 8.1.2（libavcodec 62） |
| 许可 | **LGPL-2.1-or-later**（上游声明已禁用 GPL / non-free 组件） |
| 用途 | 远程桌面软件解码后备 |
| 链接方式 | **静态**（`libavcodec.a`、`libswscale.a`、`libavutil.a`） |

链接条件见 `quick/src/main/cpp/CMakeLists.txt`：当上述 `.a` 与头文件存在时定义
`USE_FFMPEG_SOFTWARE_DECODER` 并静态链接；缺失时自动降级为硬解-only。

**这是本项目唯一带 copyleft 义务的依赖。** 静态链接触发 LGPL-2.1 §6，须做到：

1. 不得将 FFmpeg 改以专有条款分发，须保留 LGPL-2.1-or-later；
2. 向接收者提供 FFmpeg 的完整对应源码或明确获取途径；
3. **提供重新链接能力**——静态链接下通常需要一并交付本应用的目标文件（`.o`），或改用动态库；
4. 随分发附上 LGPL 许可全文（见 [`LICENSES/LGPL-2.1.txt`](LICENSES/LGPL-2.1.txt)）。

注意：LGPL **不要求** QuickTerm 整体开源，但第 3 条在实践中会带来相当的交付负担。

三种可选处理方式（任选其一）：

- **移除** `quick/libs/ffmpeg-ohos/`，让 CMake 自动降级为硬解-only，从而完全免除 LGPL 义务；
- **改为动态链接**：将 FFmpeg 构建为 `.so` 随包分发，即可用"替换共享库"的方式满足第 3 条；
- **保留静态链接**并完整履行上述 1–4 条。

---

## 三、迁移 / 移植代码

### 3.1 NyaTerm —— MIT（本项目最核心的上游依赖）

| 项目 | 说明 |
| --- | --- |
| 位置 | `quick/src/main/cpp/rust/quickterm`（`libquickterm.a`） |
| 上游 | <https://github.com/nyakang/nyaterm> 1.2.9 |
| 许可 | **MIT** |
| 版权 | `Copyright (c) 2026 Kang` |

迁移自其桌面端 Rust 后端（`src-tauri/`）：`src/config/`、`src/storage/`、`src/core/`、
`src/utils/`、`src/bridge.rs`、`src/error.rs`、`src/ffi.rs`、`src/lib.rs`、
`src/observability.rs`、`src/runtime.rs`、`src/tray.rs` 以及 `crates/otp/`。
使用侧仅剥离 Tauri 运行时、改以 NAPI + TSFN 桥接并适配 OHOS 平台。

该部分代码原始许可为 MIT。依 MIT 条款，QuickTerm 将其作为本项目的一部分以 Apache-2.0
分发；**NyaTerm 的原始版权声明与 MIT 许可全文始终保留**，见
[`LICENSES/MIT.txt`](LICENSES/MIT.txt)。逐文件映射见
[`quickterm/THIRD_PARTY_NOTICES.md`](quick/src/main/cpp/rust/quickterm/THIRD_PARTY_NOTICES.md)
与其中的 `MIGRATION_MAP.md`。

### 3.2 RemoteDeskHarmonyOS —— 仅组件级取用

见 2.1 节。该项目整体为 AGPL-3.0-or-later，但本项目**未取用**其应用源码、其
`RustDesk protocol definitions`（AGPL-3.0）或 `moonlight-common-c`（GPL-3.0-only）。
如需引入这些部分，QuickTerm 将被迫整体以 AGPL-3.0 开源，须事先审慎评估。

### 3.3 meatshell —— 未取用代码

<https://github.com/yituorou/meatshell> **未附带任何许可证文件**。本项目仅在功能取舍与
交互组织上参考其思路，**未复制其代码**，因此不构成许可义务。若未来需要复用其实现，
须先取得作者授权。

---

## 四、Rust 源码依赖

### 4.1 `vendor/` 中的定制 crate

`quick/src/main/cpp/rust/quickterm/vendor/` 下随仓库入库的第三方 crate：

| crate | 许可 | 上游 |
| --- | --- | --- |
| russh | Apache-2.0 | <https://github.com/warp-tech/russh> |
| russh-sftp | Apache-2.0 | <https://github.com/AspectUnk/russh-sftp> |
| zmodem2 | MIT OR Apache-2.0 | <https://codeberg.org/jarkko/zmodem2> |
| ironrdp-connector / -session / -tls / -client | MIT OR Apache-2.0 | <https://github.com/Devolutions/IronRDP> |
| picky | MIT OR Apache-2.0 | <https://github.com/Devolutions/picky-rs> |
| sspi | MIT OR Apache-2.0 | <https://github.com/devolutions/sspi-rs> |

各 crate 目录内保留了对应的 `LICENSE` / `LICENSE-APACHE` / `LICENSE-MIT` 文件。

### 4.2 crates.io 常规依赖

如 Tokio、rustls、ring、serde、redb、reqwest、opendal、tracing、RustCrypto 系列等，
均以 crates.io 发布版本引入，以 `Cargo.lock` 为准，绝大多数为 `MIT OR Apache-2.0`。
完整署名清单可通过 `cargo about` / `cargo deny` 生成。

---

## 五、许可全文索引

| 许可 | 文件 |
| --- | --- |
| Apache-2.0 | [`LICENSE`](LICENSE)、[`LICENSES/Apache-2.0.txt`](LICENSES/Apache-2.0.txt) |
| LGPL-2.1-or-later | [`LICENSES/LGPL-2.1.txt`](LICENSES/LGPL-2.1.txt) |
| MIT（NyaTerm） | [`LICENSES/MIT.txt`](LICENSES/MIT.txt) |
