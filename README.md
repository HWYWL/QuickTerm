# QuickTerm

> 运行在 HarmonyOS 平板 / 2-in-1 设备上的**多协议远程终端与远程桌面客户端**。

把 SSH、Telnet、串口、RDP、VNC、Redis 收进同一个窗口：左侧是会话，右侧是标签页，
终端仿真、远程桌面渲染、文件传输、端口转发与运维辅助工具共用一套底层连接与渲染管线。

- **应用名**：QuickTerm
- **Bundle Name**：`com.yi.term`
- **版本**：2.7.2（versionCode 11）
- **支持设备**：`tablet`、`2in1`
- **运行平台**：HarmonyOS，`targetSdkVersion 6.1.1(24)` / `compatibleSdkVersion 6.1.0(23)`

---

## 界面预览

| SSH 终端 | SSH 多会话 |
| :---: | :---: |
| ![SSH 终端](docs/images/ssh-1.jpg) | ![SSH 多会话](docs/images/ssh-2.jpg) |

| RDP 远程桌面 | VNC 远程桌面 |
| :---: | :---: |
| ![RDP](docs/images/rdp.jpg) | ![VNC](docs/images/vnc.jpg) |

---

## 功能特性

### 界面与交互

- 工作区三栏布局：最左功能栏（`ActivityBar`，44vp 窄图标条）+ 左侧功能面板 + 中部标签 / 终端 /
  SFTP + 右侧运行状态，左右两栏均可拖动调宽
- 左侧功能栏切换左侧面板：会话（快速连接）/ 文件（SFTP 目录树）/ 监控（含 Docker）/ AI 助手；
  再点当前项即收起侧栏，选中页随三栏折叠状态一起持久化，重启后回到上次停留的功能页
- 折叠入口统一：功能栏底部常驻收起 / 展开按钮，侧栏折叠后功能栏仍可见，作为恢复入口
- **左右分屏**：终端区可一分为二，两格各自连接、各自滚动；点哪格，键盘输入、划选与左侧面板
  就归哪格；中间分隔条可拖动（20%–80%）。入口在标签栏工具栏，需两个已连接的终端标签

### 连接协议

| 协议 | 说明 |
| --- | --- |
| **SSH** | 基于 `russh` 的完整实现，支持密码 / 公钥认证、跳板机（Proxy Jump）、`~/.ssh/config` 解析 |
| **Telnet** | 支持自动登录配置、启动命令、终端字符集协商 |
| **串口** | 波特率 / 数据位 / 停止位 / 校验可配；三种传输方式 —— **USB 串口**（自动枚举端口，需 USB 转串口模块）、**蓝牙串口 SPP**（从已配对设备中选择），两者双向透传；**本机设备**（`/dev` 节点）受沙箱限制实际不可用，仅为兼容保留 |
| **RDP** | 真实 FreeRDP 3.x 适配器 + 原生 GL 渲染，支持硬解（VideoToolbox 等）/ FFmpeg 软解后备 |
| **VNC** | 自研 RFB 引擎，支持 ZRLE 等编码、`DES` 认证、证书探测与传输层复用 |
| **Redis** | RESP 直连（`RedisClient`，**不依赖远端 `redis-cli`**），支持单机 / 集群与经跳板机的本地转发；终端内直接执行命令，右栏显示版本、运行时长、客户端数、键数、内存等运行状态与 `CLIENT LIST` 连接详情 |

### 终端能力

- VT 终端仿真（`VtTerminal`），含光标、滚动区、备用屏幕等控制序列处理
- 终端内容语法高亮与自定义**高亮规则**（`HlRuleDialog`）
- 多标签页（`TabBarView` / `TermTab`），标签可自由切换与关闭
- **快捷命令 / 片段**（`SnippetsDialog`）与**批量执行**（`BatchExecDialog`）
- **ZMODEM** 文件收发
- 粘贴确认，避免多行命令误触发

### 会话与凭据

- 会话新建/编辑弹窗支持分组、备注、认证方式、字符集、代理等高级项
- 主机密钥校验（`known_hosts`）与主机锁定（`host_locker`）
- 凭据使用 AES-256-GCM 加密落盘，主密钥由设备级密钥库保护
- **OTP** 动态口令支持
- 会话数据持久化于 `quickterm.redb` / `nyaterm.redb`

### 文件与传输

- SFTP 文件浏览、上传下载、属性查看（`FilePropsDialog`）
- 传输管理器与传输历史（`TransferManagerDialog` / `TransferHistory`）
- 端口转发 / 隧道规则管理（`TunnelDialog`）

### 远程桌面

- XComponent Surface 上的 OpenGL ES 渲染管线（`gl_renderer`）
- 帧泵 + 损伤区域累积（`rdp_frame_pump` / `rdp_damage_accumulator`），只在必要时上传纹理
- 后台帧缓存（`rdp_background_frame_cache`）与 GL 上传闸门（`rdp_gl_upload_gate`）
- 视频背压控制与性能计数器（`video_backpressure_controller` / `video_perf_counters`）
- 剪贴板双向桥接（文本）；文件剪贴板桥（`rdp_file_clipboard_bridge`）原生已备，界面尚未接入
- 键盘捕获（含 RDP 键盘捕获专用路径）；远程光标快照（`rdpGetRemoteCursor`）原生已备，界面尚未接入
- VNC 局部显示区域（`vncSelectDisplayRegion`）、RDP 显示布局请求（`rdpRequestDisplayLayout`）
  原生已备，界面尚未接入；文件剪贴板目前只有「本地 → 远端」一个方向（`rdpSetClipboardFiles`）
- RDP 诊断 HUD（`RdpDiagnosticsHud`），可实时查看连接与解码指标

### 运维辅助

- 系统信息面板（`SysInfoDialog` / `SysInfoState`）
- 实时监控面板（`MonitorPanel` / `MonitorDialog`）与仪表盘（`DashboardDialog`），
  含 CPU / 内存 / 网络 / 磁盘 / 进程，以及加速卡与容器（见下）；网络区按**下载 / 上传两条
  曲线**分列（RX 蓝、TX 绿，共用刻度），并给出峰值与采样时间窗
- 加速卡监控：NVIDIA GPU 与核显（Intel / AMD APU / ARM 上的 Mali、Adreno、Rockchip，
  纯 sysfs 探测，`monitoring/gpu`）、昇腾 NPU（`monitoring/ascend_npu`）的利用率、
  显存、温度、功耗，随监控面板 10s 轮询；ARM 平台远端装了 `inxi` 时自动用它补齐
  核显型号（设备树名字只能给出 `rk3588-mali` 这类串），未安装则在面板上提示安装
- 容器监控与管理（`monitoring/docker` / `DockerDialog`）：容器列表与实时资源占用、容器详情
  （入口、挂载、网络、重启次数）、镜像 / 卷 / 网络 / Compose 项目浏览
- 远程执行（`remote_exec`）、会话录制（`recording`）、历史检索（`history`）
- 便携快照（`portable_snapshot`）
- 导入既有终端工具配置（`importer`）：会话栏「导入连接」→ 从其他终端导入，支持 FinalShell
  （`*_connect_config.json`，可多选）、Xshell `.xts`、MobaXterm `.mxtsessions`、SecureCRT `.xml`、
  WindTerm `.sessions`、Electerm 书签 JSON。解析在 Rust（`core/importer`），并入会话列表由 ArkTS
  完成；同主机 + 同用户名 + 同端口的会话覆盖非敏感字段，**密码 / 密钥 / 分组 / 备注在导入项为空时保留原值**
- 网络状态感知：网络世代栅栏（`network_generation_fence`）+ Happy Eyeballs 连接（`happy_eyeballs_connector`）

---

## 技术架构

```
┌──────────────────────────────────────────────────────────────┐
│  ArkTS / ArkUI                                               │
│  pages/Index.ets（单页应用） + view/（54 个对话框/面板组件）   │
│  model/（VtTerminal、SyntaxHighlighter、Session、Theme…）      │
└───────────────────────────┬──────────────────────────────────┘
                            │ NAPI（模块名 quick / libquick.so）
┌───────────────────────────▼──────────────────────────────────┐
│  C++ Native（C++17，arm64-v8a）                               │
│  rdp/     FreeRDP 3.x 适配器、帧泵、剪贴板桥、认证策略          │
│  vnc/     自研 RFB 引擎（ZRLE 解码、DES、传输、证书探测）        │
│  render/  GL 渲染、硬解 / 软解、背压与性能计数                  │
│  audio/   OHAudio 播放/采集、输入与剪贴板桥                     │
│  common/  端点地址策略、Happy Eyeballs、网络世代栅栏、日志       │
│  security/ 摘要工具与主机锁                                    │
└───────────────────────────┬──────────────────────────────────┘
                            │ C ABI + TSFN 事件回推
┌───────────────────────────▼──────────────────────────────────┐
│  Rust 静态库                                                  │
│  quickcore（ssh / sftp / tunnel / credential）                │
│  quickterm（会话、终端仿真后端、录制、监控、云同步…）            │
└──────────────────────────────────────────────────────────────┘
```

**分工原则**：网络协议与状态机放在 Rust；需要直接触达系统图形/音频/输入栈的部分放在 C++；
UI 与平台能力（剪贴板、文件选择器、字体、钥匙串）留在 ArkTS，由 Rust 通过桥接层回调。

---

## 目录结构

```
QuickTerm/
├── AppScope/                     # 应用级配置与资源（bundleName、版本、图标）
├── build-profile.json5           # 签名配置、product、SDK 版本、ABI
├── oh-package.json5              # 根依赖（仅测试框架）
├── docs/images/                  # README 界面截图
└── quick/                        # 唯一 entry 模块
    ├── libs/                     # 预编译三方库
    │   ├── openssl/install/      #   OpenSSL 静态库（TLS / NLA / 摘要）
    │   ├── freerdp-ohos/         #   FreeRDP 3.x 头文件与静态库（按 ABI 分目录）
    │   └── ffmpeg-ohos/          #   FFmpeg 软件解码（可选，缺失则仅硬解）
    └── src/
        ├── main/
        │   ├── ets/
        │   │   ├── pages/Index.ets           # 主页面（单页应用）
        │   │   ├── view/                     # 对话框与面板组件
        │   │   ├── model/                     # 终端仿真、会话、主题、类型
        │   │   ├── quickability/              # 入口 Ability
        │   │   └── quickbackupability/        # 数据备份扩展
        │   ├── cpp/
        │   │   ├── CMakeLists.txt             # 原生构建总入口
        │   │   ├── napi_init.cpp              # NAPI 模块注册
        │   │   ├── extensions/                # NAPI 层与适配器契约
        │   │   ├── rdp/ vnc/ render/ audio/   # 协议与渲染管线
        │   │   ├── common/ input/ security/   # 通用工具
        │   │   └── rust/                      # Rust 源码（quickcore + quickterm）
        │   └── resources/                     # 字符串、颜色、图标、备份配置
        └── ohosTest/                          # 测试模块
```

---

## 环境要求

| 组件 | 要求 |
| --- | --- |
| DevEco Studio | 支持 `modelVersion 6.1.1` 的版本 |
| HarmonyOS SDK | API 23（compatible）/ API 24（target） |
| Node.js | 随 DevEco Studio 提供 |
| CMake | ≥ 3.5.0（构建脚本内声明） |
| Rust 工具链 | rustup + `aarch64-unknown-linux-ohos` target |
| 目标 ABI | 仅 `arm64-v8a` |

Rust 交叉编译目标：

```bash
rustup target add aarch64-unknown-linux-ohos
```

---

## 构建

1. 用 DevEco Studio 打开工程根目录。
2. 在 **Project Structure → Signing Configs** 中重新配置签名（见下节）。
3. 选择 product `default`（调试）或 `release`（发布），Build Mode 选 `debug` / `release`。
4. 执行 Build / Run。

构建过程会自动串联 Native 层：

- CMake 先调用 `cargo build --release --target aarch64-unknown-linux-ohos` 生成
  `libquickcore.a` 与 `libquickterm.a`；
- 随后编译 C++ 源并链接 FreeRDP / OpenSSL / FFmpeg 静态库与两个 Rust 静态库，
  产出 NAPI 模块 `libquick.so`。

**关于 cargo 路径**：`quick/src/main/cpp/CMakeLists.txt` 中 `RUST_CARGO` 默认为
`C:/Users/Administrator/.cargo/bin/cargo.exe`。若本机路径不同，设置环境变量 `CARGO` 覆盖即可。

**无 Rust 工具链时**：若 `cargo` 不存在但预编译静态库已就位，构建会打印警告并直接使用
预编译产物；两者皆缺则构建失败并给出提示。

**构建产物体积**：Rust 的 `target` / `target_quickterm` 目录体积可观（后者可达 20 GB），
已在 `.gitignore` 中排除，请勿入库。

---

## 签名配置

`build-profile.json5` 中定义了两套签名：

| 名称 | 用途 | 证书 |
| --- | --- | --- |
| `default` | 调试（自动签名） | `%USERPROFILE%\.ohos\config\default_QuickTerm_*.cer` |
| `release` | 发布 | 自定义证书（`QuickShell`） |

签名材料文件路径为**开发者本机绝对路径**，克隆到其他机器后需要在 DevEco Studio 中重新配置。

> 注意：更换签名材料会改变应用的 `appId`（设备端以 `oldAppIds` 记录历史身份）。
> 同一台设备从旧签名切换到新签名时，安装无法作为同一应用的覆盖升级处理。

---

## 权限

| 权限 | 用途 |
| --- | --- |
| `ohos.permission.INTERNET` | 建立 SSH / Telnet / RDP / VNC 等网络连接 |
| `ohos.permission.READ_PASTEBOARD` | 远程桌面需要把剪贴板内容粘贴到远端主机 |
| `ohos.permission.ACCESS_BLUETOOTH` | 枚举已配对的蓝牙设备并建立串口 SPP 透传（仅在使用蓝牙串口时申请） |

---

## 说明与限制

- 目前为**单页面应用**（`pages/Index`），设置类功能均以对话框/面板形式承载。
- 本机 PTY 终端未在此平台上实现（沙箱内无法创建 PTY）。当前终端类会话覆盖 **SSH** / **Telnet** /
  **串口**（本机 / USB / 蓝牙 SPP）/ **Redis**，远程桌面覆盖 **RDP** / **VNC**。
- **分屏**仅支持左右两格，状态不跨重启保留；非活动窗格只做渲染与点击聚焦，
  划选、搜索与迷你地图只作用于活动窗格（这些状态按标签归属，不随窗格复制）。
- HarmonyOS 沙箱内应用访问不到 `/dev/tty*`，串口实际可用的是 **USB 串口**（`@ohos.usbManager.serial`，
  API 19+，需 USB 转串口模块，首次访问端口由系统弹窗授权）与 **蓝牙串口 SPP**（`@ohos.bluetooth.socket`）；
  「本机设备」传输方式仅为兼容保留。USB 传输方式下流控不生效（由系统串口能力驱动）。
- FFmpeg 软件解码为可选依赖：缺少时自动降级为纯硬件解码路径。
- Debug 构建下 VNC 热路径（线协议 / 传输 / 引擎）单独开启 `-O2`，避免全屏 ZRLE 解码被人为拖慢。
- 链接期已启用 `--gc-sections` / `--exclude-libs=ALL` / `--icf=all` 做体积裁剪；
  Rust 侧 `[profile.release]` 使用 `codegen-units = 1` 但**不开启 LTO**（两个 `staticlib`
  各自静态链接 Rust 标准库，开启 LTO 会产生重复符号）。

---

## 更新日志

> **发版清单**：改 `AppScope/app.json5` 的 `versionName` 与 `versionCode`（`versionCode` 必须递增，
> 否则应用市场无法判定为新版本），并同步 `quick/src/main/ets/model/Version.ets` 里的 `APP_VERSION` ——
> 界面显示的版本号（关于弹窗、监控边栏、配置包元数据）都从那一处取，两处对不上即视为发版未完成。
> 再把上文「版本」一行改掉，并在**顶部**追加一节。
>
> 每节正文可直接复用作应用市场的「更新说明」，建议按 `新增` / `优化` / `修复` 归类，
> 避免出现无法核实的话术。

### 2.7.2（versionCode 11）

**新增**

- **从其他终端导入会话**：会话栏「导入连接」→「从其他终端导入」，支持 FinalShell（`*_connect_config.json`，
  可多选）、Xshell `.xts`、MobaXterm `.mxtsessions`、SecureCRT `.xml`、WindTerm `userdata` 目录、
  Electerm 书签 JSON，以及本应用导出的 QuickTerm JSON。
  - 选完文件先预览：来源、解析到的会话数、哪些条目会被覆盖、解析警告，确认后才写入会话列表。
  - 同主机 + 同用户名 + 同端口的会话就地更新非敏感字段；密码 / 密钥 / 分组 / 备注在导入项为空时
    保留原有值，不会被清空。
  - WindTerm 启用了主密码时，可直接在面板里输入主密码再解析。

**优化**

- **运行状态栏三段式**：上段「资源 / 网络 / 磁盘」、中段「加速卡与容器」、下段「进程（Redis 会话为客户端）」，
  三段各自滚动，磁盘挂载再多也不会把进程区挤出屏幕；顶部状态头与底部执行结果条保持固定。
- **资源环形图**：原来的两行趋势柱条换成 CPU、内存、硬盘三个环形图，环下只留标签。
  硬盘按整盘口径统计 —— 所有 `/dev` 文件系统按设备去重后汇总（btrfs 子卷、bind mount 不会重复计入），
  百分比 = 已用 ÷（已用 + 可用），与 `df` 的 Use% 一致；配色为蓝 / 绿 / 琥珀。
- **进程列表聚焦前 12**：进程轮询只取 CPU 占用最高的 12 个（`ps` 与 busybox `top` 两条采集路径同步收窄），
  界面更清爽，刷新也更省通道。

**修复**

- 磁盘采集补上 USED 列，不再用「总量 − 可用」推算已用：ext4 等文件系统的保留块（默认 5%）
  会被误算成已用，整盘百分比凭空偏高几个点。

<details>
<summary>历史版本（2.7.1 及更早）</summary>

### 2.7.1（versionCode 10）

**新增**

- **按键浮层**：按下功能键或 Ctrl / Alt 组合键时，终端底部浮出按键名（`Ctrl+C`、`Esc`、`↑` 等）
  并自动淡出，录屏、教学时能看清每一步操作。普通字符不显示 —— 避免把输入的密码投到屏幕上。
- **专注模式**：标签栏工具栏一键隐藏功能栏、两侧面板、标签栏与触屏按键栏，终端铺满整屏；
  右上角保留「退出专注」浮标。切换后按新尺寸重排远端 PTY，不会停在旧宽度换行。

**优化**

- 切换外观主题时增加一次淡出过渡。颜色 token 通过整树重建生效、没有可插值的中间态，
  因此改用「盖一层等于新底色的薄幕再淡出」，把硬切换变成一次转场。

### 2.7.0（versionCode 9）

**新增**

- 新增**左右分屏**：终端区可切成两格，各自连接一台主机、各自滚动与换行，互不干扰，
  适合「一屏看日志、一屏敲命令」或对照两台机器操作。
  - 入口在标签栏工具栏（1×2 网格图标），开启条件是**两个已连接的终端标签**。
  - 点哪一格，键盘输入、划选与左侧文件 / 监控面板就归哪一格；非活动格顶部压一条强调色细边。
  - 中间分隔条可拖动，两格宽度在 20%–80% 之间调整，拖动后两侧按新宽度重新换行。
  - 关闭任一格所在的标签会自动退出分屏。

**优化**

- 监控栏网络区改为**下载 / 上传双曲线**（RX 蓝、TX 绿，共用刻度），并显示峰值与采样时间窗。
  此前上传方向没有历史序列，图上只有一条下载曲线，「下载很大、上传很小」读不出方向。

**修复**

- 修复 RDP 会话点「测试连接」提示「RDP 连接暂未支持」的问题：测试改为复用正式连接前
  的证书预检，能区分「主机名解析失败」「端口未开放」「不是 RDP 服务」「证书存在风险」
  等具体情况，不再只有一句笼统提示。

### 2.6.4（versionCode 8）

**新增**

- 串口新增「传输方式」，三选一：**本机设备**（读 `/dev` 节点）、**USB 串口**（插上 USB 转串口模块后自动
  枚举端口，选中即用）、**蓝牙串口 SPP**（从已配对设备列表中挑一台，点一下就连）。三者共用同一套
  波特率 / 数据位 / 停止位 / 校验参数。
- 串口收发双向打通：设备发来的字节实时渲染到终端，终端里输入的内容原样发往设备。USB 设备拔出、
  端口被系统回收时链路会自行断开并说明原因，不会停在「已连接」的假象上。
- 新增 `ohos.permission.ACCESS_BLUETOOTH` 权限与用途说明：枚举蓝牙设备前先申请授权，避免直接枚举失败。

**优化**

- 串口标签自动收起「运行状态」与「文件」区：串口没有远端 shell 可采指标，也没有文件通道，
  收起后整块版面让给终端；切回 SSH 等协议会自动还原。该自动收起不写入配置，
  避免下次启动时面板莫名处于收起状态。
- 串口新建弹窗按传输方式给出针对性提示：USB 需配合转接模块、首次访问端口由系统弹窗授权；
  蓝牙需先在系统设置中完成配对，对端须监听标准 SPP 服务；并说明 USB 通道下流控不生效。

**修复**

- 修复会话错误提示被二次编码的问题：底层上报的失败原因在界面上会多出一层转义引号
  （显示成 `"\"…\""`），不像原文，容易被误判为链路本身没通；现已还原为原始文本。

### 2.5.4（versionCode 7）

**新增**

- 新增「端口占用」插件：列出已连接主机上正在监听的端口及其占用进程，支持「按端口 / 按进程」两种
  视图，可按协议、是否全网可达筛选，并检索端口 / 进程 / 服务名；命中不宜外放的常见服务
  （Redis、MySQL、Docker API、MongoDB 等）会标红提示，并可就地终止占用进程释放端口。
- 新增「纯色壁纸」分类：设置里可直接选纯色底，含影青、沧浪两档淡色。

**优化**

- 默认外观改为「百搭」主题 + 纯色「极光」壁纸。
- 浅色壁纸自动适配：表面阶梯、文字、描边与按钮整体切到浅色档，插件卡片、输入框、设置项
  不再出现压在浅底上的深色块；终端配色与终端底色不受影响。
- 标签栏选中态与弹窗蒙层改为跟随壁纸明暗，不再使用写死的半透明黑。

**修复**

- 修复「端口占用」插件左侧点选不联动右侧详情、协议筛选按钮高亮不跟随点击的问题。
- 修复「端口占用」插件搜索框被筛选按钮挤压、提示文字被截断的问题。

### 2.4.3（versionCode 6）

**新增**

- 新增隔空传送：把「会话 / 分组 / 命令片段 / SFTP 收藏 / 文本高亮规则」加密打包，一抓一放送到另一台设备，
  对方只新增不覆盖；也支持在主界面直接抓放。
- 新增隔空传送收文件：对方把文件投过来即进入当前会话的上传队列，落到文件面板的当前目录
  （有独立开关，避免常驻监听抢占投递）。
- 新增终端内 ZMODEM 传输（`rz` / `sz`）：远端执行 `sz` 可直接接收文件并导出到本地，远端执行 `rz`
  可直接挑选本地文件发送；带进度、暂停与中止，中止会通知远端并复位其终端。
- 新增连续任务（长时任务）：文件传输、会话录制、批量执行与容器操作在退到后台后继续运行，不再被系统冻结中断。
- 新增连接诊断面板：连接参数、延迟实测（一次真实远端往返）、逐跳路由（mtr / traceroute）、DNS 解析链、
  TLS 证书与到期日、常用端口连通矩阵，以及连接/断线诊断日志尾部，可一键复制诊断信息
  （逐跳与 DNS / TLS 检测由远端工具执行，本机不发起这些探测）。
- 新增 SFTP 下载队列：勾选多个文件或目录一次入队，串行下载互不打断，队列长度在传输管理中可见。
- 新增 SFTP 操作日志：列目录、新建、重命名、移动、删除、写文件与传输收尾都留下带时间戳的流水，
  下发与结果成对显示，便于回看「刚才那一下到底发出去了没有」。
- 新增危险命令防护：清盘、抹写设备、删除家目录、清库、强制推送等危险命令在执行前拦下，
  高危操作需逐字输入确认词才放行，拦截记入操作日志。
- 新增「危险规则」插件：防护内置 14 条规则，可在插件中心**逐条开关**、把某条从「高危」调为
  「提醒」或反之，也能自定义规则（名称 / 正则 / 等级 / 说明）；改动即时生效并持久化，
  内置规则升级不会覆盖你调过的档位。插件开关即防护总开关。
- 新增性能面板：主线程阻塞次数与最差耗时、界面顿挫（自采样补上系统 1000 ms 阈值以下的顿挫）、
  JS 异常与未捕获 rejection、冻屏与原生故障计数，以及内存（PSS / ArkTS 堆 / 原生堆）、
  GC 次数与耗时、CPU 占用；卡顿时可先看这里判断是不是应用自身的问题，诊断信息可一键复制。
- 新增存储占用与清理：数据库、数据库迁移备份、会话录像、诊断日志、传输与临时缓存各占多少一目了然，
  并显示分区总容量与剩余；可分类清理，录像还能按「保留最近 7 天 / 30 天 / 全部」清理。
  边界明确：数据库本体永不清理、缓存只清应用自己的临时产物（不碰进行中的传输与框架缓存）、
  录像不会并入「一键清理」，必须由你选保留期。
- 新增会话回放（时间机器）：录制好的会话可按时间轴回放，支持倍速、拖动跳转与按命令跳转，
  画面由终端模拟器重建（进度条、刷屏都会重演），并可导出。

**优化**

- 弹窗关闭新增粒子溶解动效。
- 启动画面图标换成本应用自己的 logo（此前仍是模板默认图标）。
- 录制状态条新增实时文件大小，录制了多少一眼可见（此前只有时长）。
- 下载与上传统一为队列语义：取消即中止整批，重试自动排队，不再被「已有下载进行中」挡回。
- 文件面板新增「下载」入口，勾选多个文件后可一键入队。
- 危险命令防护收进插件中心统一开关（终端右键菜单不再重复提供入口，避免两处状态不一致）。

**修复**

- 修复 ZMODEM 传输中途取消后终端出现满屏乱码的问题（取消后会丢弃仍在途的传输数据）。
- 修复通过 `rz` 上传时远端文件名被加上本地临时前缀的问题。
- 修复远端已有同名文件时被误报为「目标目录不可写」并中断整批传输的问题：
  现改为跳过该文件、其余照常发送，并明确提示未覆盖。
- 修复文件夹（目录）下载一直失败的问题：此前会卡在保存选择器预建的同名占位文件上；现在统一在沙箱内打包为
  同名的 .zip 保存（直接落地为文件夹经真机验证会被系统拒绝写入，故不再尝试）。
- 修复录制文件大小长期显示为 0 的问题（改为读取录制内核的已写与排队字节）。
- 修复文件区域隐藏命令后不自动向下的问题。
- 修复退到后台后资源阈值告警不再推送的问题。

### 2.2.1（versionCode 4）

**新增**

- 新增 Redis 会话：新建会话可选 Redis（单机 / 集群，支持经跳板机），连上后直接在终端里执行命令。
- 新增触屏按键栏插件：终端下方常驻 Esc、Tab、方向键、Ctrl 组合与常用符号，键位可自选。
- 新增资产大盘：汇总全部会话的在线状态、资源趋势与历史活跃度。
- 新增日志迷你地图：终端右缘一张缩略图呈现整个回滚缓冲，点按或拖动即可跳转。
- 新增进程因果链：一眼看清一个进程由谁拉起、如何启动。
- 新增 AI 问答：选中终端内容即可直接向大模型提问。
- 新增 7 套外观主题：苹果磨砂、苹果液态玻璃、鸿蒙沉浸光感、Windows 98、Windows XP、Windows 11 亚克力、无障碍高对比。
- 新增文本高亮，内置 12 条预设规则（IP 与端口、日志等级、文件权限、时间、链接等）。
- 新增更多渐变壁纸（含亮色预设「樱桃白」）、数据同步、日志录制与 SFTP 文件分类。
- 内置功能收进插件中心统一起停，可打开的插件支持固定到标题栏。

**优化**

- SFTP 文件与目录可直接拖到终端：目录 cd 过去，文件插入远端路径，拖到终端外即下载。
- 下载不再自动弹出传输管理窗口，进度直接显示在文件面板顶部。
- 一轮性能优化（缓存系统调用、长列表懒加载、高亮扫描提速）与界面统一（描边、动画、点击反馈、弹窗可拖动）。

**修复**

- 修复经跳板机的会话被误标为离线红点、连接成功后不转绿的问题。
- 修复「测试连接」不支持私钥认证、不经跳板机导致误报连不上的问题。
- 修复跳板机连接失败、鼠标点击无响应、弹窗无法拖动、壁纸切换异常、OpenWrt 等非标准系统断连、RDP / VNC 工具栏黑边。

### 2.1.0（versionCode 3）

**新增 4 种连接方式**

- 🖥 **RDP 远程桌面**：原生 GL 渲染 + 硬件解码，画面流畅，软件解码为后备路径
- 🖥 **VNC 远程桌面**：RFB 引擎，支持 ZRLE 等编码
- 🔌 **串口调试**：波特率 / 数据位 / 停止位 / 校验 / 流控可配，自动枚举本机串口设备
- 📞 **Telnet**：支持自动登录配置与启动命令

**连接体验**

- ⚡️ IPv4 / IPv6 并发竞速（Happy Eyeballs）+ 网络世代栅栏，消除连接卡顿

**运维监控**

- 🎛 **加速卡监控**：NVIDIA GPU、核显（Intel / AMD APU / ARM SoC）与昇腾 NPU 的利用率、
  显存、温度、功耗，直接并入右侧监控栏
- 🐳 **容器监控与管理**：容器列表 + 实时资源占用，容器详情（入口 / 挂载 / 网络 / 重启次数），
  以及镜像、卷、网络、Compose 项目浏览

**其他**

- 📦 包体积优化
- 🔐 补齐开源许可信息（[`LICENSE`](LICENSE) / [`NOTICE`](NOTICE) / [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)）

### 2.0.0（versionCode 2）

- 首个发布版本：SSH 终端、SFTP 文件传输、端口转发 / 隧道
- 多标签终端、会话管理与凭据加密（AES-256-GCM）
- 服务器大盘、批量执行、实时监控面板

</details>

---

## 致谢

QuickTerm 的实现建立在众多开源项目之上，在此向作者与社区致以诚挚感谢。
下列项目名称均可点击跳转至对应仓库。

### 特别感谢

以下三个项目对本项目的成型有直接帮助，单独列出：

- [**RemoteDeskHarmonyOS**](https://github.com/Mydstiny/RemoteDeskHarmonyOS) —— 面向 HarmonyOS NEXT 的
  原生多协议远程桌面客户端（ArkUI + C/C++ NAPI + Rust，覆盖 RDP / RustDesk / SSH / SFTP / VNC /
  Moonlight）。**QuickTerm 所用的 OHOS 预编译 FreeRDP / WinPR 链路来自该项目**：
  `quick/libs/freerdp-ohos/arm64-v8a` 下的 21 个库文件与其上游**逐文件 SHA256 完全一致**。
  随之受益的还有该项目提交给 FreeRDP 的一组补丁——IP 字面量省略 TLS SNI、有界双栈 TCP 竞速、
  网关安全的双栈路由、OHOS 线程终止修复；本仓库 `rdp/` 管线的地址族策略与连接竞速正是建立在这套
  改动之上。取用的是该项目**声明为 Apache-2.0 的 `freerdp-ohos` 组件**，未取用其 AGPL-3.0
  应用代码，许可边界详见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
- [**meatshell**](https://github.com/yituorou/meatshell) —— 轻量、低内存占用的 SSH / 终端客户端
  （Rust + [Slint](https://slint.dev)，灵感源自 FinalShell），把资源监控侧栏、会话管理与多标签
  终端整合在同一工作区。作为同领域的先行项目，它为本项目的功能取舍与交互组织提供了重要参照
  （该项目未附带许可证文件，本项目仅作思路参照，未复制其代码）。
- [**NyaTerm**](https://github.com/nyakang/nyaterm) —— 基于 Tauri、React 与 Rust 的现代远程终端
  工作台，在单一桌面客户端内集成 SSH、本地 Shell、Telnet、串口、RDP、VNC、SFTP、隧道、OTP 与
  加密同步。**QuickTerm 的 HarmonyOS Rust 后端即由 NyaTerm 的桌面端 Rust 后端
  （`src-tauri/`）迁移而来**：`quick/src/main/cpp/rust/quickterm` 下的 `src/`
  （`config` / `core` / `storage` / `utils` 等）与 `crates/otp` 均出自该项目，
  逐文件映射见其 [`MIGRATION_MAP.md`](quick/src/main/cpp/rust/quickterm/MIGRATION_MAP.md)。
  使用侧仅剥离 Tauri 运行时、改以 NAPI + TSFN 桥接并适配 OHOS 平台。该部分代码原始许可为 MIT，
  现作为 QuickTerm 的一部分以 Apache-2.0 分发，NyaTerm 的原始版权声明与 MIT 许可全文始终保留，
  见 [`LICENSES/MIT.txt`](LICENSES/MIT.txt) 与
  [`quickterm/THIRD_PARTY_NOTICES.md`](quick/src/main/cpp/rust/quickterm/THIRD_PARTY_NOTICES.md)。
  这是本项目最核心的上游依赖，特此郑重致谢。

感谢三位作者 [@Mydstiny](https://github.com/Mydstiny)、[@yituorou](https://github.com/yituorou)
与 [@nyakang](https://github.com/nyakang)。

### 协议引擎与编解码

| 项目 | 版本 | 在本项目中的作用 |
| --- | --- | --- |
| [**FreeRDP**](https://github.com/FreeRDP/FreeRDP) | 3.26.1 | RDP 协议实现，`rdp/` 原生管线的基础（含 WinPR 与客户端通道） |
| [**IronRDP**](https://github.com/Devolutions/IronRDP) | 0.17 | RDP 协议实现（`ironrdp-client` / `-session` / `-connector` / `-tls` 套件） |
| [**russh**](https://github.com/warp-tech/russh) | 0.49 | SSH 协议栈（含 `russh-config`、`russh-util`、`pageant`） |
| [**russh-sftp**](https://github.com/AspectUnk/russh-sftp) | 2.x | SFTP 文件传输 |
| [**russh-cryptovec**](https://github.com/warp-tech/russh) | 0.48 | SSH 加密缓冲区 |
| [**vt100-rust**](https://github.com/doy/vt100-rust) | 0.15.2 | VT 终端状态机 |
| [**zmodem2**](https://codeberg.org/jarkko/zmodem2) | 0.5.0 | ZMODEM 文件收发 |
| [**OpenSSL**](https://github.com/openssl/openssl) | 3.4.1 | FreeRDP 的 TLS / NLA 与主机锁摘要 |
| [**FFmpeg**](https://github.com/FFmpeg/FFmpeg) | 8.x（libavcodec 62） | 远程桌面软件解码后备：`libavcodec` / `libswscale` / `libavutil` |
| [**picky-rs**](https://github.com/Devolutions/picky-rs) | — | X.509 证书处理 |
| [**sspi-rs**](https://github.com/devolutions/sspi-rs) | — | NTLM / NLA 认证 |

### 基础设施

| 项目 | 在本项目中的作用 |
| --- | --- |
| [**Tokio**](https://github.com/tokio-rs/tokio) | 异步运行时，网络 / 文件 / 进程 IO |
| [**rustls**](https://github.com/rustls/rustls) + [**ring**](https://github.com/briansmith/ring) | 纯 Rust TLS（鸿蒙 musl 无系统 TLS，这条路径是必需的） |
| [**RustCrypto**](https://github.com/RustCrypto) | `aes-gcm` / `aes` / `cbc` / `sha1` / `sha2` / `sha3` / `hmac` / `pbkdf2` / `md-5` 等加密原语 |
| [**Serde**](https://github.com/serde-rs/serde) | 序列化，NAPI 与 Rust 之间的数据交换 |
| [**redb**](https://github.com/cberner/redb) | 嵌入式数据库，承载会话、历史与快捷命令 |
| [**Apache OpenDAL**](https://github.com/apache/opendal) | 云同步后端：OneDrive / Google Drive / 阿里云盘 / S3 / WebDAV |
| [**Reqwest**](https://github.com/seanmonstar/reqwest) | 云同步与网盘的 HTTP 客户端 |
| [**tracing**](https://github.com/tokio-rs/tracing) | 日志与可观测性 |
| [**futures-rs**](https://github.com/rust-lang/futures-rs) | 异步流与组合子 |
| [**tokio-socks**](https://github.com/sfackler/tokio-socks) | SOCKS 代理 |
| [**notify**](https://github.com/notify-rs/notify) | 文件变更监听 |

### 工具库

| 项目 | 在本项目中的作用 |
| --- | --- |
| [**nucleo**](https://github.com/helix-editor/nucleo) | 模糊匹配，用于搜索与过滤 |
| [**encoding_rs**](https://github.com/hsivonen/encoding_rs) | 终端字符集转换 |
| [**quick-xml**](https://github.com/tafia/quick-xml) | XML 解析 |
| [**zip-rs**](https://github.com/zip-rs/zip2) | 归档读写，配置导入导出 |
| [**rust-url**](https://github.com/servo/rust-url) | URL 解析 |
| [**uuid**](https://github.com/uuid-rs/uuid) | 标识符生成 |
| [**base64**](https://github.com/marshallpierce/rust-base64) | Base64 编解码 |
| [**rust-hex**](https://github.com/KokaKiwi/rust-hex) | 十六进制编解码 |
| [**rand**](https://github.com/rust-random/rand) | 随机数 |
| [**regex**](https://github.com/rust-lang/regex) | 正则匹配 |
| [**thiserror**](https://github.com/dtolnay/thiserror) | 错误类型派生 |
| [**time**](https://github.com/time-rs/time) | 时间格式化与时区 |
| [**lazy_static**](https://github.com/rust-lang-nursery/lazy-static.rs) | 惰性静态初始化 |
| [**smallvec**](https://github.com/servo/rust-smallvec) | 小容量向量优化 |
| [**zeroize**](https://github.com/RustCrypto/utils) | 敏感数据擦除 |
| [**strip-ansi-escapes**](https://github.com/luser/strip-ansi-escapes) | ANSI 转义剥离 |

### 向上游反馈的本地修补

为适配 HarmonyOS 运行时限制，仓库内 `vendor/` 保留了两处补丁，原项目同样值得致谢：

- [**russh-cryptovec**](https://github.com/warp-tech/russh)（`rust/vendor/russh-cryptovec`）：
  OHOS 应用的 `RLIMIT_MEMLOCK` 很小，`mlock` 失败会导致原实现 panic，表现为 SSH 会话运行
  数十秒后被静默杀死。补丁将 `mlock` / `munlock` 失败降级为忽略。
- [**vt100**](https://github.com/doy/vt100-rust)（`rust/vendor/vt100`）：缺少 deferred wrap
  处理，恰好写满一行宽度再跟 `\r\n` 会多出一个空行（宽 `ls` 输出、长 banner 行下方
  「凸出一块」）。补丁在 `lf()` 中实现延迟换行。

---

## 许可证

本项目以 **Apache-2.0** 发布，全文见 [`LICENSE`](LICENSE)，归属声明见 [`NOTICE`](NOTICE)。

发行产物中包含若干第三方组件，各自适用其原始许可，完整的来源、许可与义务记录在
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。其中两项需要特别注意：

- **NyaTerm（MIT）**：本项目的鸿蒙 Rust 后端主体代码由其迁移而来。该部分代码原始许可为 MIT，
  现作为 QuickTerm 的一部分以 Apache-2.0 分发，NyaTerm 的原始版权声明与 MIT 许可全文保留在
  [`LICENSES/MIT.txt`](LICENSES/MIT.txt)。
- **FFmpeg（LGPL-2.1-or-later）**：`quick/libs/ffmpeg-ohos` 以**静态库**形式链接进 `libquick.so`，
  触发 LGPL-2.1 §6 的重新链接义务。若不依赖软件解码，可移除该目录，让 `CMakeLists.txt` 自动降级为
  硬解-only，从而完全免除该义务。

---

<p align="center">感谢所有开源作者</p>
