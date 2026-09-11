# 第三方组件声明

本目录（`quick/src/main/cpp/rust/quickterm`）是 QuickTerm 面向 HarmonyOS 的后端静态库
（`libquickterm.a`，经 NAPI 桥接）。其中的主体代码**迁移自下列上游项目**，并非原创。
依据上游许可要求，在此保留其版权声明与许可全文。

---

## 1. NyaTerm —— 主体代码来源

| 项目 | 说明 |
| --- | --- |
| 上游仓库 | <https://github.com/nyakang/nyaterm> |
| 上游版本 | 1.2.9 |
| 许可 | MIT |
| 版权 | Copyright (c) 2026 Kang |

### 迁移范围

NyaTerm 的桌面端 Rust 后端位于其 `src-tauri/`，以 Tauri 2 + React 为运行环境。
本目录的以下部分由该后端迁移而来，逐文件映射见同目录下的 `MIGRATION_MAP.md`：

- `src/config/`、`src/storage/`、`src/core/`、`src/utils/`
- `src/bridge.rs`、`src/error.rs`、`src/ffi.rs`、`src/lib.rs`、
  `src/observability.rs`、`src/runtime.rs`、`src/tray.rs`
- `crates/otp/`

### 为适配 HarmonyOS / NAPI 所作的改适

- 移除 Tauri 运行时依赖，改为 NAPI + TSFN 桥接（见 `src/ffi.rs`、`src/bridge.rs`）
- 剥离桌面专有模块与 Tauri 窗口 / 插件体系
- 调整部分依赖以适配 OHOS 目标平台

> 上述改适属于移植适配，**不改变代码的 MIT 授权状态**。原代码的著作权仍归 NyaTerm 作者所有。

### 上游许可全文

```text
MIT License

Copyright (c) 2026 Kang

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## 2. 定制的第三方 crate（`vendor/`）

`vendor/` 下为随本目录一同入库的第三方 crate，多数保留了上游的 LICENSE 文件。
以下表格为索引，具体条款以各 crate 目录内的许可文本及其 crate 元数据为准。

| crate | 版本 | 许可 | 上游仓库 |
| --- | --- | --- | --- |
| russh | 0.62.1 | Apache-2.0 | <https://github.com/warp-tech/russh> |
| russh-sftp | 2.3.0 | Apache-2.0 | <https://github.com/AspectUnk/russh-sftp> |
| zmodem2 | 0.5.0 | MIT OR Apache-2.0 | <https://codeberg.org/jarkko/zmodem2> |
| ironrdp-connector | 0.10.0 | MIT OR Apache-2.0 | <https://github.com/Devolutions/IronRDP> |
| ironrdp-session | 0.11.0 | MIT OR Apache-2.0 | <https://github.com/Devolutions/IronRDP> |
| ironrdp-tls | 0.2.2 | MIT OR Apache-2.0 | <https://github.com/Devolutions/IronRDP> |
| ironrdp-client | 0.1.0（镜像副本） | MIT OR Apache-2.0 | <https://github.com/Devolutions/IronRDP> |
| picky | 7.0.0-rc.25 | MIT OR Apache-2.0 | <https://github.com/Devolutions/picky-rs> |
| sspi | 0.21.0 | MIT OR Apache-2.0 | <https://github.com/devolutions/sspi-rs> |

各 crate 随附的许可文件：

| crate | 目录内许可文件 |
| --- | --- |
| russh | `vendor/russh/LICENSE.txt`（Apache-2.0） |
| russh-sftp | 无独立许可文件，许可由 `Cargo.toml` 的 `license = "Apache-2.0"` 声明 |
| zmodem2 | `vendor/zmodem2/LICENSE-APACHE`、`vendor/zmodem2/LICENSE-MIT` |
| ironrdp-connector | `LICENSE-APACHE`、`LICENSE-MIT` |
| ironrdp-session | `LICENSE-APACHE`、`LICENSE-MIT` |
| ironrdp-tls | `LICENSE-APACHE`、`LICENSE-MIT` |
| ironrdp-client | 无独立许可文件，适用 IronRDP 仓库的整体许可 |
| picky | `vendor/picky/LICENSE-APACHE`、`vendor/picky/LICENSE-MIT` |
| sspi | `vendor/sspi/LICENSE-APACHE`、`vendor/sspi/LICENSE-MIT` |

---

## 3. 本地适配改动说明

本项目对上述组件做了以下本地适配，均在上游许可条款下分发，未额外附加限制。

### 3.1 `[patch.crates-io]` 重定向

`Cargo.toml` 通过 `[patch.crates-io]` 将以下 crate 指向 `vendor/` 中的本地副本，
以替代 crates.io 上的版本：

- `ironrdp-connector`、`ironrdp-client`、`ironrdp-session`、`ironrdp-tls`
- `picky`、`sspi`

### 3.2 诊断计数器

`vendor/ironrdp-session` 中增加了 `BITMAP_STATS` 诊断计数，用于统计位图更新情况
（见 `vendor/ironrdp-session/src/fast_path.rs`、`vendor/ironrdp-session/src/lib.rs`）。
该改动仅为排查画面刷新问题所加的观测手段，不改变原有协议行为。

### 3.3 OHOS 交叉编译环境

`.cargo/config.toml` 配置了 `aarch64-unknown-linux-ohos` 与 `x86_64-unknown-linux-ohos`
的 linker、sysroot，以及 `ring`（`vendor/russh` 0.62 的 crypto backend）所需的 C 工具链；
构建输出定向至 `target_quickterm/`，该目录已在仓库根 `.gitignore` 中排除。
