# the minimum version of CMake.
cmake_minimum_required(VERSION 3.5.0)
project(QuickTerm)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

include_directories(${NATIVERENDER_ROOT_PATH}
                    ${NATIVERENDER_ROOT_PATH}/include)

# ── quickcore (Rust) ─────────────────────────────────────────────────────────
# QuickTerm 核心的鸿蒙静态库，由 cargo 预编译（见 rust/ 目录）。
# CMake 按当前 ABI 选择对应的 .a：arm64-v8a → aarch64-unknown-linux-ohos，
# x86_64 → x86_64-unknown-linux-ohos。
if(CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64")
    set(RUST_TARGET "aarch64-unknown-linux-ohos")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|amd64")
    set(RUST_TARGET "x86_64-unknown-linux-ohos")
else()
    set(RUST_TARGET "aarch64-unknown-linux-ohos")
endif()

set(RUST_OUT_LIB ${NATIVERENDER_ROOT_PATH}/rust/target_ohos/${RUST_TARGET}/release/libquickcore.a)
message(STATUS "quickcore rust lib: ${RUST_OUT_LIB}")

# 自动编译 Rust 静态库：DevEco 一键构建时若 Rust 源码有更新，先跑 cargo build。
# cargo 路径按本机 rustup 默认安装位置；如有差异可修改 RUST_CARGO 变量。
# 产物固定到 target_ohos（与 rust/.cargo/config.toml 的 target-dir 一致）。
if(DEFINED ENV{CARGO})
    set(RUST_CARGO "$ENV{CARGO}")
else()
    set(RUST_CARGO "C:/Users/Administrator/.cargo/bin/cargo.exe")
endif()

# 本机未安装 cargo（rustup）时，退回使用已预编译好的静态库，避免阻断整包构建。
if(EXISTS "${RUST_CARGO}")
    set(RUST_CARGO_AVAILABLE TRUE)
else()
    set(RUST_CARGO_AVAILABLE FALSE)
    message(WARNING
        "未找到 cargo（${RUST_CARGO}）：跳过 Rust 源码重建，直接使用预编译静态库。"
        "安装 rustup 后会自动恢复按源码增量重建。")
endif()

# 注意：GLOB 在 configure 期展开并缓存到 .cxx。新增/删除 .rs 文件后必须重新 configure
# （修改本文件即可触发 ninja 重跑 cmake），否则 ninja 仍会要求已删除的旧文件。
# 依赖必须覆盖 src 下全部 .rs。此前只列了 lib.rs/ssh.rs/sftp.rs，改动其它模块
# （例如 core/monitoring/gpu.rs）时 ninja 认为 libquickcore.a 仍是最新的，cargo
# 根本不会执行，产物静默停留在旧版本。
file(GLOB_RECURSE RUST_CORE_SOURCES
    ${NATIVERENDER_ROOT_PATH}/rust/src/*.rs)

if(RUST_CARGO_AVAILABLE)
    add_custom_command(
        OUTPUT ${RUST_OUT_LIB}
        COMMAND ${RUST_CARGO} build --release --target ${RUST_TARGET}
        WORKING_DIRECTORY ${NATIVERENDER_ROOT_PATH}/rust
        DEPENDS
            ${NATIVERENDER_ROOT_PATH}/rust/Cargo.toml
            ${RUST_CORE_SOURCES}
            ${NATIVERENDER_ROOT_PATH}/rust/.cargo/config.toml
        COMMENT "Building quickcore (Rust) for ${RUST_TARGET}"
        VERBATIM
    )
    add_custom_target(quickcore ALL DEPENDS ${RUST_OUT_LIB})
elseif(EXISTS ${RUST_OUT_LIB})
    add_custom_target(quickcore ALL DEPENDS ${RUST_OUT_LIB})
else()
    message(FATAL_ERROR
        "quickcore 静态库缺失且本机无 cargo：${RUST_OUT_LIB}\n"
        "请安装 Rust 工具链（rustup）后重新构建。")
endif()

# ── quickterm (Rust) ──────────────────────────────────────────────────────────
# QuickTerm 后端静态库。cargo 在 rust/quickterm 目录执行（其 .cargo/config.toml
# 配置了 target_quickterm 输出目录 + 鸿蒙 clang/llvm-ar 交叉编译环境变量，供
# vendor russh 0.62 的 ring C 代码编译）。
set(QUICKTERM_OUT_LIB ${NATIVERENDER_ROOT_PATH}/rust/quickterm/target_quickterm/${RUST_TARGET}/release/libquickterm.a)
message(STATUS "quickterm rust lib: ${QUICKTERM_OUT_LIB}")

# 同上：依赖覆盖 src 下全部 .rs（约 200 个模块）。只列 lib.rs/ffi.rs 会让
# 子模块改动（如 core/monitoring/gpu.rs）无法触发 cargo 重建。
file(GLOB_RECURSE QUICKTERM_RUST_SOURCES
    ${NATIVERENDER_ROOT_PATH}/rust/quickterm/src/*.rs)

if(RUST_CARGO_AVAILABLE)
    add_custom_command(
        OUTPUT ${QUICKTERM_OUT_LIB}
        COMMAND ${RUST_CARGO} build --release --target ${RUST_TARGET}
        WORKING_DIRECTORY ${NATIVERENDER_ROOT_PATH}/rust/quickterm
        DEPENDS
            ${NATIVERENDER_ROOT_PATH}/rust/quickterm/Cargo.toml
            ${QUICKTERM_RUST_SOURCES}
            ${NATIVERENDER_ROOT_PATH}/rust/quickterm/.cargo/config.toml
        COMMENT "Building quickterm (Rust) for ${RUST_TARGET}"
        VERBATIM
    )
    add_custom_target(quickterm ALL DEPENDS ${QUICKTERM_OUT_LIB})
elseif(EXISTS ${QUICKTERM_OUT_LIB})
    add_custom_target(quickterm ALL DEPENDS ${QUICKTERM_OUT_LIB})
else()
    message(FATAL_ERROR
        "quickterm 静态库缺失且本机无 cargo：${QUICKTERM_OUT_LIB}\n"
        "请安装 Rust 工具链（rustup）后重新构建。")
endif()

# ═══════════════════════════════════════════════════════════════════════════
# RDP 原生管线
#   放弃 IronRDP（Rust quickterm）承载 RDP，改用真实 FreeRDP 3.x + 原生 GL 渲染：
#     rdp/        — FreeRDP 适配器、帧泵、损伤累积、剪贴板桥
#     render/     — GL 渲染器（XComponent Surface）+ 硬解/软解
#     audio/      — OHAudio 播放/采集 + 输入/剪贴板桥
#     common/     — 端点地址策略、网络世代栅栏、日志
#     extensions/ — 适配器契约（header-only 注册表）+ RDP-only NAPI 层
# ═══════════════════════════════════════════════════════════════════════════

set(QT_LIBS_DIR ${NATIVERENDER_ROOT_PATH}/../../../libs)
if(CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64|arm64")
    set(OHOS_ARCH "arm64-v8a")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|amd64")
    set(OHOS_ARCH "x86_64")
else()
    set(OHOS_ARCH "arm64-v8a")
endif()
message(STATUS "QuickTerm: OHOS_ARCH=${OHOS_ARCH}, libs=${QT_LIBS_DIR}")

set(QT_RDP_SOURCES
    # ── 适配器契约 / NAPI 层 ──
    extensions/rdp_napi.cpp
    extensions/session_teardown_executor.cpp
    # ── 通用工具 ──
    common/endpoint_address_policy.cpp
    common/happy_eyeballs_connector.cpp
    common/network_generation_fence.cpp
    common/safe_log.cpp
    input/remote_cursor_snapshot.cpp
    # ── RDP 协议适配器 ──
    rdp/freerdp_adapter.cpp
    rdp/rdp_audio_policy.cpp
    rdp/rdp_auth_identity_policy.cpp
    rdp/rdp_auth_mode_policy.cpp
    rdp/rdp_background_frame_cache.cpp
    rdp/rdp_damage_accumulator.cpp
    rdp/rdp_frame_pump.cpp
    rdp/rdp_frame_scheduler.cpp
    rdp/rdp_file_clipboard_bridge.cpp
    rdp/rdp_file_clipboard_offer.cpp
    rdp/rdp_gl_upload_gate.cpp
    rdp/rdp_graphics_lifecycle.cpp
    # ── VNC 协议适配器（RFB 引擎，复用同一套渲染 / 输入 / 剪贴板管线）──
    vnc/vnc_adapter.cpp
    vnc/vnc_cursor_protocol.cpp
    vnc/vnc_des.cpp
    vnc/vnc_rfb_protocol.cpp
    vnc/vnc_certificate_probe.cpp
    vnc/vnc_transport.cpp
    vnc/vnc_rfb_engine.cpp
    # ── 渲染管线 ──
    render/gl_renderer.cpp
    render/hw_decoder.cpp
    render/software_decoder.cpp
    render/shared_session_context.cpp
    render/video_backpressure_controller.cpp
    render/video_perf_counters.cpp
    video/video_activity_state.cpp
    # ── 音频 / 输入 / 剪贴板 ──
    audio/audio_activity_state.cpp
    audio/audio_capturer.cpp
    audio/audio_player.cpp
    audio/audio_queue_policy.cpp
    audio/clipboard_bridge.cpp
    audio/input_handler.cpp
    # ── 安全（主机锁 / 摘要工具）──
    security/crypto_utils.cpp
    security/host_locker.cpp
)

add_definitions(-DUSE_REAL_FREERDP -DWITH_FREERDP_DEPRECATED)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fexceptions -frtti")

# ── 体积优化：链接期裁剪 ─────────────────────────────────────────────────────
# 此前 libquick.so 高达 66MB，其中 .text 42.8MB / .dynstr 3.2MB，原因是没有做
# 任何链接期回收：FreeRDP / OpenSSL / FFmpeg / 两个 Rust 静态库里大量本应用从未
# 调用的代码被整段保留。以下选项只丢弃「链接不可达」的内容，不改变任何运行行为。
#   1) -ffunction-sections / -fdata-sections：每个函数、数据独立成节。
#      （Rust 侧本身已是每函数一节，无需重复设置。）
#   2) --gc-sections：回收所有不可达节——体积收益的主体。
#   3) --exclude-libs=ALL：把静态库符号降为 local。既压缩 .dynstr/.dynsym，
#      也让 --gc-sections 能真正回收这些「原本被当成导出符号」的代码。
#   4) --icf=all：合并完全相同的函数体（lld 支持）。
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -ffunction-sections -fdata-sections")
set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -ffunction-sections -fdata-sections")
set(CMAKE_SHARED_LINKER_FLAGS
    "${CMAKE_SHARED_LINKER_FLAGS} -Wl,--gc-sections -Wl,--exclude-libs=ALL -Wl,--icf=all")

# ── 第三方库位置 ──
set(QT_OPENSSL_DIR ${QT_LIBS_DIR}/openssl/install)
set(QT_FREERDP_DIR ${QT_LIBS_DIR}/freerdp-ohos/${OHOS_ARCH})
set(QT_FFMPEG_DIR ${QT_LIBS_DIR}/ffmpeg-ohos/${OHOS_ARCH})

include_directories(
    ${NATIVERENDER_ROOT_PATH}
    ${NATIVERENDER_ROOT_PATH}/common
    ${NATIVERENDER_ROOT_PATH}/extensions
    ${NATIVERENDER_ROOT_PATH}/rdp
    ${NATIVERENDER_ROOT_PATH}/vnc
    ${NATIVERENDER_ROOT_PATH}/render
    ${NATIVERENDER_ROOT_PATH}/video
    ${NATIVERENDER_ROOT_PATH}/audio
    ${NATIVERENDER_ROOT_PATH}/input
    ${NATIVERENDER_ROOT_PATH}/security
    ${NATIVERENDER_ROOT_PATH}/ssh
)

# ── FreeRDP 3.x 头文件与静态库 ──
# 只允许「包含 freerdp/ 或 winpr/ 子目录的目录」作为 include 根：
#   freerdp-ohos/include        → 源码树公共头 <freerdp/...>
#   freerdp-ohos/winpr/include  → 源码树公共头 <winpr/...>
#   <abi>/include               → 该 ABI 生成的 <freerdp/config.h> 等
#   <abi>/winpr/include         → 该 ABI 生成的 <winpr/config.h> 等
#
# 切勿把 .../include/freerdp 或 .../include/winpr 本身加进来：那会让
# <assert.h> / <config.h> / <version.h> 等系统头被 WinPR 同名头遮蔽，
# 从而出现 WINPR_ASSERT / WINPR_ENDIAN_CAST 未定义的伪错误。
include_directories(
    ${QT_LIBS_DIR}/freerdp-ohos/include
    ${QT_LIBS_DIR}/freerdp-ohos/winpr/include
    ${QT_FREERDP_DIR}/include
    ${QT_FREERDP_DIR}/winpr/include
)
if(NOT EXISTS ${QT_FREERDP_DIR}/libfreerdp3.a)
    message(FATAL_ERROR
        "缺少 FreeRDP 预编译库：${QT_FREERDP_DIR}/libfreerdp3.a\n"
        "请确认 quick/libs/freerdp-ohos/${OHOS_ARCH}/ 下存在 "
        "libfreerdp3.a / libwinpr3.a / libfreerdp-client-channels.a。")
endif()
add_library(freerdp3 STATIC IMPORTED)
set_target_properties(freerdp3 PROPERTIES
    IMPORTED_LOCATION ${QT_FREERDP_DIR}/libfreerdp3.a)
add_library(winpr3 STATIC IMPORTED)
set_target_properties(winpr3 PROPERTIES
    IMPORTED_LOCATION ${QT_FREERDP_DIR}/libwinpr3.a)
add_library(freerdp_client_channels STATIC IMPORTED)
set_target_properties(freerdp_client_channels PROPERTIES
    IMPORTED_LOCATION ${QT_FREERDP_DIR}/libfreerdp-client-channels.a)

# ── OpenSSL 静态库（FreeRDP TLS/NLA + 主机锁摘要）──
include_directories(${QT_OPENSSL_DIR}/include)
add_library(qt_ssl STATIC IMPORTED)
set_target_properties(qt_ssl PROPERTIES
    IMPORTED_LOCATION ${QT_OPENSSL_DIR}/${OHOS_ARCH}/lib/libssl.a)
add_library(qt_crypto STATIC IMPORTED)
set_target_properties(qt_crypto PROPERTIES
    IMPORTED_LOCATION ${QT_OPENSSL_DIR}/${OHOS_ARCH}/lib/libcrypto.a)

# ── FFmpeg 软件解码后备（可选，缺失时自动降级为硬解-only）──
set(QT_FFMPEG_LIBS "")
if(EXISTS ${QT_FFMPEG_DIR}/include/libavcodec/avcodec.h AND
   EXISTS ${QT_FFMPEG_DIR}/lib/libavcodec.a AND
   EXISTS ${QT_FFMPEG_DIR}/lib/libavutil.a AND
   EXISTS ${QT_FFMPEG_DIR}/lib/libswscale.a)
    include_directories(${QT_FFMPEG_DIR}/include)
    add_definitions(-DUSE_FFMPEG_SOFTWARE_DECODER)
    set(QT_FFMPEG_LIBS
        ${QT_FFMPEG_DIR}/lib/libavcodec.a
        ${QT_FFMPEG_DIR}/lib/libswscale.a
        ${QT_FFMPEG_DIR}/lib/libavutil.a)
    message(STATUS "QuickTerm: FFmpeg software decoder enabled")
else()
    message(STATUS "QuickTerm: FFmpeg software decoder not found, hardware-only")
endif()

# ── quick (NAPI 模块) ───────────────────────────────────────────────────────
# ArkTS 侧模块名仍为 libquick.so：Rust 侧继续承载 SSH/SFTP/终端（quickcore/quickterm），
# RDP 改由原生 FreeRDP 管线实现，导出 rdp* 系列接口（见 extensions/rdp_napi.cpp）。
add_library(quick SHARED
    napi_init.cpp
    ${QT_RDP_SOURCES})
target_compile_options(quick PRIVATE -Wno-deprecated-declarations)
# VNC 全屏 ZRLE 解码即使在被签名的 Debug HAP 里也是生产速率代码：
# 保留符号与断言，但只对热路径（线协议 / 传输 / 引擎）开 O2，
# 否则一帧 5.4 MP 在 Debug 下会被人为放慢到数秒级。
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    set_property(SOURCE
        vnc/vnc_rfb_protocol.cpp
        vnc/vnc_transport.cpp
        vnc/vnc_rfb_engine.cpp
        APPEND PROPERTY COMPILE_OPTIONS -O2)
endif()
target_link_libraries(quick PUBLIC
    # OHOS 基础
    libace_napi.z.so libace_ndk.z.so libtime_service_ndk.so libhilog_ndk.z.so z
    # 渲染：EGL / GLES / NativeImage / NativeWindow
    libEGL.so libGLESv3.so libnative_image.so libnative_window.so libnative_drawing.so
    # 硬件解码
    libnative_media_codecbase.so libnative_media_core.so libnative_media_vdec.so libqos.so
    # 音频
    libohaudio.so
    # 网络观测
    libnet_connection.so
    # 安全
    libhuks_ndk.z.so libohcrypto.so
    # RDP 后端
    freerdp_client_channels freerdp3 winpr3 qt_ssl qt_crypto
    ${QT_FFMPEG_LIBS}
    ${RUST_OUT_LIB} ${QUICKTERM_OUT_LIB})
