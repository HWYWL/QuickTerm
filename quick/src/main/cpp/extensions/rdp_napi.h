/*
 * QuickTerm — RDP-only NAPI 层
 * ---------------------------------------------------------------------------
 * 本文件是原生 RDP 管线接入 QuickTerm 的出口声明。
 *
 * 设计取舍：RDP 的 NAPI 导出独立成文件，只暴露 RDP 接口，不与其他协议的
 * 导出混在一起，也不引入 SSH/VNC 之外的额外依赖。驱动同一套原生内核：
 *
 *   rdp/freerdp_adapter.*     真实 FreeRDP 3.x 会话适配器
 *   render/gl_renderer.*      XComponent Surface + EGL/GLES 渲染
 *   render/hw_decoder.*       OH_AVCodec 硬解（H.264/HEVC）
 *   audio/  (audio_player/audio_capturer/input_handler/clipboard_bridge)
 *                             OHAudio 播放/采集、输入、剪贴板
 *   input/remote_cursor_snapshot.*   远端光标快照
 *
 * ArkTS 侧的模块仍是 libquick.so（模块名 quick），RDP 接口以 rdp 前缀导出。
 */
#ifndef QUICKTERM_EXTENSIONS_RDP_NAPI_H
#define QUICKTERM_EXTENSIONS_RDP_NAPI_H

#include "napi/native_api.h"

namespace RdpNapi {

/**
 * 向 libquick.so 的 exports 对象注册全部 RDP 接口。
 *
 * 由 napi_init.cpp 的模块初始化函数调用（与 Rust 侧 ssh/sftp 接口共用同一
 * exports 对象）。
 */
napi_value Init(napi_env env, napi_value exports);

}  // namespace RdpNapi

#endif  // QUICKTERM_EXTENSIONS_RDP_NAPI_H
