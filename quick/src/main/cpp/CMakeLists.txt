# the minimum version of CMake.
cmake_minimum_required(VERSION 3.5.0)
project(QuickTerm)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

include_directories(${NATIVERENDER_ROOT_PATH}
                    ${NATIVERENDER_ROOT_PATH}/include)

# ── meatcore (Rust) ─────────────────────────────────────────────────────────
# meatshell 核心的鸿蒙移植静态库，由 cargo 预编译（见 rust/ 目录）。
# CMake 按当前 ABI 选择对应的 .a：arm64-v8a → aarch64-unknown-linux-ohos，
# x86_64 → x86_64-unknown-linux-ohos。
if(CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64")
    set(RUST_TARGET "aarch64-unknown-linux-ohos")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|amd64")
    set(RUST_TARGET "x86_64-unknown-linux-ohos")
else()
    set(RUST_TARGET "aarch64-unknown-linux-ohos")
endif()

set(RUST_LIB_DIR ${NATIVERENDER_ROOT_PATH}/rust/target_ohos/${RUST_TARGET}/release)
if(NOT EXISTS ${RUST_LIB_DIR}/libmeatcore.a)
    set(RUST_LIB_DIR ${NATIVERENDER_ROOT_PATH}/rust/target_ohos/${RUST_TARGET}/debug)
endif()
# 兼容旧目录（target/）：部分 ABI 的 .a 可能仍编译在旧目录
if(NOT EXISTS ${RUST_LIB_DIR}/libmeatcore.a)
    set(RUST_LIB_DIR ${NATIVERENDER_ROOT_PATH}/rust/target/${RUST_TARGET}/release)
endif()
if(NOT EXISTS ${RUST_LIB_DIR}/libmeatcore.a)
    set(RUST_LIB_DIR ${NATIVERENDER_ROOT_PATH}/rust/target/${RUST_TARGET}/debug)
endif()
message(STATUS "meatcore rust lib: ${RUST_LIB_DIR}/libmeatcore.a")

# 自动编译 Rust 静态库：DevEco 一键构建时若 Rust 源码有更新，先跑 cargo build。
# cargo 路径按本机 rustup 默认安装位置；如有差异可修改 RUST_CARGO 变量。
# 产物固定到 target_ohos（与 rust/.cargo/config.toml 的 target-dir 一致）。
if(DEFINED ENV{CARGO})
    set(RUST_CARGO "$ENV{CARGO}")
else()
    set(RUST_CARGO "C:/Users/Administrator/.cargo/bin/cargo.exe")
endif()

set(RUST_OUT_LIB ${NATIVERENDER_ROOT_PATH}/rust/target_ohos/${RUST_TARGET}/release/libmeatcore.a)

add_custom_command(
    OUTPUT ${RUST_OUT_LIB}
    COMMAND ${RUST_CARGO} build --release --target ${RUST_TARGET}
    WORKING_DIRECTORY ${NATIVERENDER_ROOT_PATH}/rust
    DEPENDS
        ${NATIVERENDER_ROOT_PATH}/rust/Cargo.toml
        ${NATIVERENDER_ROOT_PATH}/rust/src/lib.rs
        ${NATIVERENDER_ROOT_PATH}/rust/src/ssh.rs
        ${NATIVERENDER_ROOT_PATH}/rust/src/sftp.rs
        ${NATIVERENDER_ROOT_PATH}/rust/.cargo/config.toml
    COMMENT "Building meatcore (Rust) for ${RUST_TARGET}"
    VERBATIM
)
add_custom_target(meatcore ALL DEPENDS ${RUST_OUT_LIB})

add_library(quick SHARED napi_init.cpp)
target_link_libraries(quick PUBLIC libace_napi.z.so libtime_service_ndk.so ${RUST_LIB_DIR}/libmeatcore.a)
