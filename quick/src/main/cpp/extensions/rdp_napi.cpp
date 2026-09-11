/**
 * rdp_napi.cpp — RDP-only 会话编排层（FreeRDP 后端）
 *
 * 设计原则：
 *   - 渲染 / 解码 / 音频 / 输入 / 剪贴板 子模块各自持有 NAPI 入口
 *     （RendererNapi / DecoderNapi / AudioPlayerNapi / InputHandlerNapi /
 *      ClipboardBridgeNapi），本文件只做「会话编排」，不做协议细节。
 *   - 逐帧数据完全不经过 ArkTS：FreeRDP 回调 → 本文件的 owner 校验 →
 *     RendererNapi::PresentRawBgraActive / DecoderNapi::DecodeActiveNative。
 *   - 会话身份 = {sessionId, generation, ownerToken}。三个分量都非零才有效，
 *     旧会话的迟到帧不可能污染新画面。
 *
 * JS 接口统一以 `rdp` 前缀导出（见 types/libquick/Index.d.ts）。
 */

#include "rdp_napi.h"

#include "extensions/protocol_adapter.h"
#include "rdp/freerdp_adapter.h"
#include "vnc/vnc_adapter.h"
#include "vnc/vnc_certificate_probe.h"
#include "vnc/vnc_rfb_engine.h"
#include "render/gl_renderer.h"
#include "render/hw_decoder.h"
#include "render/shared_session_context.h"
#include "render/video_perf_counters.h"
#include "audio/audio_player.h"
#include "audio/clipboard_bridge.h"
#include "audio/input_handler.h"
#include "input/remote_cursor_snapshot.h"

#include <napi/native_api.h>
#include <hilog/log.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <vector>

namespace {

constexpr unsigned int kRdpLogDomain = 0xD001100;
#define RDP_TAG "QuickRdpNapi"
#define RDP_LOGI(...) OH_LOG_Print(LOG_APP, LOG_INFO, kRdpLogDomain, RDP_TAG, __VA_ARGS__)
#define RDP_LOGW(...) OH_LOG_Print(LOG_APP, LOG_WARN, kRdpLogDomain, RDP_TAG, __VA_ARGS__)
#define RDP_LOGE(...) OH_LOG_Print(LOG_APP, LOG_ERROR, kRdpLogDomain, RDP_TAG, __VA_ARGS__)

// ============================================================
// 会话上下文
// ============================================================

/**
 * 一个远程会话的原生上下文（RDP / VNC 共用）。
 *
 * 持有 ProtocolAdapter 基类指针：渲染、输入、剪贴板、光标等 NAPI 入口
 * 全部按 sessionId 查表后走虚接口，因此天然协议无关；只有 RDP 专有扩展
 * （显示布局、owner 注入）才需要向下转型。
 *
 * 生命周期由 ArkTS 显式驱动：rdpConnect / vncConnect 创建 → rdpDisconnect 关闭。
 * 适配器回调只捕获 weak_ptr，避免 ctx ↔ adapter 的循环引用。
 */
struct RdpSessionContext {
    enum class Lifecycle : int { Active = 0, Closing = 1, Closed = 2 };

    int32_t sessionId = 0;
    uint64_t generation = 0;
    uint64_t ownerToken = 0;
    std::shared_ptr<ProtocolAdapter> adapter;
    std::atomic<int> lifecycle {static_cast<int>(Lifecycle::Active)};

    Render::DecoderSessionIdentity identity() const {
        Render::DecoderSessionIdentity id;
        id.sessionId = static_cast<uint64_t>(sessionId);
        id.generation = generation;
        id.ownerToken = ownerToken;
        return id;
    }

    bool isActive() const {
        return lifecycle.load(std::memory_order_acquire) ==
            static_cast<int>(Lifecycle::Active);
    }
};

std::mutex g_sessionsMutex;
std::map<int32_t, std::shared_ptr<RdpSessionContext>> g_sessions;
std::atomic<int32_t> g_nextSessionId {1};
std::atomic<uint64_t> g_nextGeneration {1};
std::atomic<uint64_t> g_nextOwnerToken {1};

std::shared_ptr<RdpSessionContext> FindSession(int32_t sessionId) {
    std::lock_guard<std::mutex> lock(g_sessionsMutex);
    auto it = g_sessions.find(sessionId);
    return it == g_sessions.end() ? nullptr : it->second;
}

/** 向下转型为 RDP 适配器；非 RDP 会话返回 nullptr。 */
std::shared_ptr<FreeRdpAdapter> AsRdpAdapter(const std::shared_ptr<ProtocolAdapter>& adapter) {
    return std::dynamic_pointer_cast<FreeRdpAdapter>(adapter);
}

bool IsVncAdapter(const std::shared_ptr<ProtocolAdapter>& adapter) {
    return std::dynamic_pointer_cast<VncAdapter>(adapter) != nullptr;
}

/**
 * 会话 owner 的注入晚于 setSessionIdentity，且不属于 ProtocolAdapter 契约
 * （两个协议各自声明了同名非虚成员），因此这里显式分派。
 */
void ApplySessionOwner(const std::shared_ptr<ProtocolAdapter>& adapter,
                       const Render::DecoderSessionIdentity& owner) {
    if (!adapter) {
        return;
    }
    if (auto rdp = AsRdpAdapter(adapter)) {
        rdp->setSessionOwner(owner);
        return;
    }
    if (auto vnc = std::dynamic_pointer_cast<VncAdapter>(adapter)) {
        vnc->setSessionOwner(owner);
    }
}

// ============================================================
// 连接状态事件（跨线程 → ArkTS）
// ============================================================

struct StateEventPayload {
    int32_t sessionId = 0;
    int32_t state = 0;
    std::string message;
};

std::atomic<napi_threadsafe_function> g_stateTsfn {nullptr};

void CallJsStateCallback(napi_env env, napi_value jsCb, void* /*context*/, void* data) {
    std::unique_ptr<StateEventPayload> payload(static_cast<StateEventPayload*>(data));
    if (env == nullptr || jsCb == nullptr || !payload) {
        return;
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    napi_value argv[3] = {nullptr, nullptr, nullptr};
    napi_create_int32(env, payload->sessionId, &argv[0]);
    napi_create_int32(env, payload->state, &argv[1]);
    napi_create_string_utf8(env, payload->message.c_str(), NAPI_AUTO_LENGTH, &argv[2]);
    napi_value result = nullptr;
    napi_call_function(env, undefined, jsCb, 3, argv, &result);
}

/** 从任意线程投递一条连接状态事件；无订阅者时静默丢弃。 */
void EmitState(int32_t sessionId, ConnectionState state, const std::string& message) {
    napi_threadsafe_function tsfn = g_stateTsfn.load(std::memory_order_acquire);
    if (tsfn == nullptr) {
        return;
    }
    auto* payload = new (std::nothrow) StateEventPayload {
        sessionId, static_cast<int32_t>(state), message};
    if (payload == nullptr) {
        return;
    }
    if (napi_call_threadsafe_function(tsfn, payload, napi_tsfn_nonblocking) != napi_ok) {
        delete payload;
    }
}

// ============================================================
// 协议回调 → 原生渲染 / 解码 / 音频
// ============================================================

void OnVideoFrame(const std::shared_ptr<RdpSessionContext>& ctx, const VideoFrame& frame) {
    if (!ctx || !ctx->isActive()) {
        return;
    }
    if (frame.data == nullptr || frame.size == 0 || frame.width <= 0 || frame.height <= 0) {
        return;
    }
    const Render::DecoderSessionIdentity owner = ctx->identity();

    if (frame.codec == CodecType::RAW_BGRA) {
        // RDP GDI / VNC RAW 直出：BGRA 像素直接上传到活动渲染器。
        // 注意：会话 generation 由 g_nextGeneration 分配，渲染器 generation 由
        // g_rendererGeneration 分配，二者是两套独立计数器，数值不会相等。若直接
        // 传 ctx->generation，PresentRawBgra*Active 会判定为陈旧帧
        // (GenerationMismatch) 并整帧丢弃 —— VNC 直出路径表现为连上后一直黑屏。
        // 这里取与 owner 匹配的渲染器 presentation target 的 generation。
        const RdpPresentationTarget target = RendererNapi::GetActivePresentationTarget(owner);
        if (!target.ready()) {
            if (frame.dirtyX < 0) {
                RDP_LOGW("RAW frame dropped: rejection=%{public}d sessGen=%{public}llu "
                         "rendererGen=%{public}llu %{public}dx%{public}d",
                         static_cast<int32_t>(target.rejection),
                         static_cast<unsigned long long>(ctx->generation),
                         static_cast<unsigned long long>(target.generation),
                         frame.width, frame.height);
            }
            return;
        }
        const uint64_t presentationGeneration = target.generation;
        if (frame.dirtyX >= 0 && frame.dirtyWidth > 0 && frame.dirtyHeight > 0) {
            RendererNapi::PresentRawBgraRectActive(
                owner, frame.data, frame.size, frame.width, frame.height, frame.stride,
                frame.dirtyX, frame.dirtyY, frame.dirtyWidth, frame.dirtyHeight,
                presentationGeneration);
        } else {
            RendererNapi::PresentRawBgraActive(
                owner, frame.data, frame.size, frame.width, frame.height, frame.stride,
                presentationGeneration);
        }
        return;
    }

    // GFX H.264 / H.265：交给硬件解码器，解码结果走 NativeImage → GL。
    DecoderNapi::DecodeActiveNative(owner, frame);
}

void OnAudioData(const std::shared_ptr<RdpSessionContext>& ctx, const AudioData& audio) {
    if (!ctx || !ctx->isActive()) {
        return;
    }
    if (audio.data == nullptr || audio.size == 0) {
        return;
    }
    AudioPlayerNapi::DispatchActiveNative(
        ctx->identity(), audio.data, audio.size, audio.sampleRate, audio.channels);
}

void OnConnectionState(const std::shared_ptr<RdpSessionContext>& ctx, ConnectionState state,
                       const std::string& message) {
    if (!ctx) {
        return;
    }
    EmitState(ctx->sessionId, state, message);
    RDP_LOGI("session %{public}d state=%{public}d %{public}s", ctx->sessionId,
             static_cast<int>(state), message.c_str());
}

// ============================================================
// 会话关闭（幂等）
// ============================================================

void CloseSession(const std::shared_ptr<RdpSessionContext>& ctx) {
    if (!ctx) {
        return;
    }
    int expected = static_cast<int>(RdpSessionContext::Lifecycle::Active);
    if (!ctx->lifecycle.compare_exchange_strong(
            expected, static_cast<int>(RdpSessionContext::Lifecycle::Closing))) {
        return; // 已在关闭流程中
    }
    const Render::DecoderSessionIdentity owner = ctx->identity();

    if (ctx->adapter) {
        ctx->adapter->setVideoCallback(nullptr);
        ctx->adapter->setAudioCallback(nullptr);
        ctx->adapter->setConnectionStateCallback(nullptr);
        ctx->adapter->disconnect();
        // VncAdapter::disconnect() 是有界的：由回调线程发起的 stop 不能阻塞调用方。
        // 因此普通拆除路径必须等延迟 worker 越过 done fence，否则 ArkTS 可能在
        // 旧 socket 仍被回收线程持有时就开始新连接。
        if (IsVncAdapter(ctx->adapter)) {
            if (!VncRfbEngine::drainDeferredJoinsWithin(std::chrono::seconds(10))) {
                RDP_LOGE("VNC deferred worker did not reach done fence");
            }
        }
    }

    // 先撤销共享接收器，再清理活动句柄；旧帧在此之后不可能落地。
    Render::DeactivateSharedSessionSinks(owner);
    DecoderNapi::ClearActiveSessionId(owner);
    RendererNapi::ClearActiveSessionOwner(owner);
    AudioPlayerNapi::ClearActiveSessionOwner(owner);
    InputHandler::instance().setActiveAdapter(nullptr);

    ctx->lifecycle.store(static_cast<int>(RdpSessionContext::Lifecycle::Closed),
                         std::memory_order_release);
}

void EraseSession(int32_t sessionId) {
    std::lock_guard<std::mutex> lock(g_sessionsMutex);
    g_sessions.erase(sessionId);
}

// ============================================================
// NAPI 参数工具
// ============================================================

bool IsNullOrUndefined(napi_env env, napi_value value) {
    if (value == nullptr) {
        return true;
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok) {
        return true;
    }
    return type == napi_undefined || type == napi_null;
}

std::string GetOptString(napi_env env, napi_value value) {
    if (IsNullOrUndefined(env, value)) {
        return {};
    }
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        return {};
    }
    std::string out;
    out.resize(length + 1); // napi 写入包含结尾 NUL，预留一个额外字节
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, value, out.data(), length + 1, &copied) != napi_ok) {
        return {};
    }
    out.resize(copied);
    return out;
}

int32_t GetOptInt(napi_env env, napi_value value, int32_t fallback = 0) {
    if (IsNullOrUndefined(env, value)) {
        return fallback;
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok) {
        return fallback;
    }
    if (type == napi_string) {
        const std::string text = GetOptString(env, value);
        if (text.empty()) {
            return fallback;
        }
        try {
            return static_cast<int32_t>(std::stol(text));
        } catch (...) {
            return fallback;
        }
    }
    int32_t out = fallback;
    if (napi_get_value_int32(env, value, &out) != napi_ok) {
        return fallback;
    }
    return out;
}

int64_t GetOptInt64(napi_env env, napi_value value, int64_t fallback = 0) {
    if (IsNullOrUndefined(env, value)) {
        return fallback;
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok) {
        return fallback;
    }
    if (type == napi_string) {
        const std::string text = GetOptString(env, value);
        if (text.empty()) {
            return fallback;
        }
        try {
            return std::stoll(text);
        } catch (...) {
            return fallback;
        }
    }
    int64_t out = fallback;
    if (napi_get_value_int64(env, value, &out) != napi_ok) {
        return fallback;
    }
    return out;
}

bool GetOptBool(napi_env env, napi_value value, bool fallback = false) {
    if (IsNullOrUndefined(env, value)) {
        return fallback;
    }
    bool out = fallback;
    if (napi_get_value_bool(env, value, &out) != napi_ok) {
        return fallback;
    }
    return out;
}

/** 读取对象上的命名字段（不存在时返回 nullptr，不抛异常）。 */
napi_value GetNamedField(napi_env env, napi_value object, const char* name) {
    if (object == nullptr) {
        return nullptr;
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, object, &type) != napi_ok || type != napi_object) {
        return nullptr;
    }
    bool has = false;
    if (napi_has_named_property(env, object, name, &has) != napi_ok || !has) {
        return nullptr;
    }
    napi_value value = nullptr;
    if (napi_get_named_property(env, object, name, &value) != napi_ok) {
        return nullptr;
    }
    return value;
}

std::string ReadStringField(napi_env env, napi_value object, const char* name) {
    return GetOptString(env, GetNamedField(env, object, name));
}

int32_t ReadIntField(napi_env env, napi_value object, const char* name, int32_t fallback = 0) {
    return GetOptInt(env, GetNamedField(env, object, name), fallback);
}

bool ReadBoolField(napi_env env, napi_value object, const char* name, bool fallback = false) {
    return GetOptBool(env, GetNamedField(env, object, name), fallback);
}

napi_value MakeInt(napi_env env, int32_t value) {
    napi_value out = nullptr;
    napi_create_int32(env, value, &out);
    return out;
}

napi_value MakeInt64(napi_env env, int64_t value) {
    napi_value out = nullptr;
    napi_create_int64(env, value, &out);
    return out;
}

napi_value MakeBool(napi_env env, bool value) {
    napi_value out = nullptr;
    napi_get_boolean(env, value, &out);
    return out;
}

napi_value MakeString(napi_env env, const std::string& value) {
    napi_value out = nullptr;
    napi_create_string_utf8(env, value.c_str(), value.size(), &out);
    return out;
}

void SetObjInt(napi_env env, napi_value obj, const char* name, int32_t value) {
    napi_set_named_property(env, obj, name, MakeInt(env, value));
}

void SetObjInt64(napi_env env, napi_value obj, const char* name, int64_t value) {
    napi_set_named_property(env, obj, name, MakeInt64(env, value));
}

void SetObjBool(napi_env env, napi_value obj, const char* name, bool value) {
    napi_set_named_property(env, obj, name, MakeBool(env, value));
}

void SetObjString(napi_env env, napi_value obj, const char* name, const std::string& value) {
    napi_set_named_property(env, obj, name, MakeString(env, value));
}

} // namespace

namespace {

// ============================================================
// 连接配置解析（JS object → ConnectionConfig）
// ============================================================

CodecType ParseCodec(const std::string& text) {
    if (text == "h265" || text == "H265" || text == "hevc") {
        return CodecType::H265;
    }
    if (text == "auto" || text == "AUTO") {
        return CodecType::AUTO;
    }
    return CodecType::H264;
}

RdpAuthenticationMode ParseRdpAuthMode(const std::string& text) {
    if (text == "blank_password" || text == "blank") {
        return RdpAuthenticationMode::BlankPassword;
    }
    if (text == "restricted_admin" || text == "restrictedAdmin") {
        return RdpAuthenticationMode::RestrictedAdmin;
    }
    return RdpAuthenticationMode::Password;
}

ConnectionConfig ParseRdpConfig(napi_env env, napi_value object) {
    ConnectionConfig cfg;
    if (object == nullptr) {
        return cfg;
    }

    cfg.host = ReadStringField(env, object, "host");
    cfg.port = ReadIntField(env, object, "port", 3389);
    cfg.username = ReadStringField(env, object, "username");
    cfg.password = ReadStringField(env, object, "password");
    cfg.domain = ReadStringField(env, object, "domain");
    cfg.width = ReadIntField(env, object, "width", 1920);
    cfg.height = ReadIntField(env, object, "height", 1080);
    cfg.colorDepth = ReadIntField(env, object, "colorDepth", 32);

    const std::string codecText = ReadStringField(env, object, "codec");
    cfg.codec = codecText.empty() ?
        static_cast<CodecType>(ReadIntField(env, object, "codecId",
                                            static_cast<int32_t>(CodecType::H264))) :
        ParseCodec(codecText);

    cfg.targetServerName = ReadStringField(env, object, "targetServerName");
    cfg.clientHostname = ReadStringField(env, object, "clientHostname");
    cfg.customHostname = ReadStringField(env, object, "customHostname");
    if (cfg.targetServerName.empty()) {
        cfg.targetServerName = ReadStringField(env, object, "serverName");
    }

    cfg.multiMonitor = ReadBoolField(env, object, "multiMonitor", false);
    cfg.monitorCount = ReadIntField(env, object, "monitorCount", 1);

    cfg.rdpDesktopScaleFactor = ReadIntField(env, object, "desktopScaleFactor", 100);
    cfg.rdpDeviceScaleFactor = ReadIntField(env, object, "deviceScaleFactor", 100);
    cfg.rdpDesktopPhysicalWidthMm = ReadIntField(env, object, "desktopPhysicalWidthMm", 0);
    cfg.rdpDesktopPhysicalHeightMm = ReadIntField(env, object, "desktopPhysicalHeightMm", 0);
    cfg.rdpDesktopOrientation = ReadIntField(env, object, "desktopOrientation", 0);

    const std::string authModeText = ReadStringField(env, object, "rdpAuthMode");
    cfg.rdpAuthMode = authModeText.empty() ?
        static_cast<RdpAuthenticationMode>(ReadIntField(env, object, "rdpAuthModeId", 0)) :
        ParseRdpAuthMode(authModeText);
    cfg.rdpAuthIdentityMode = ReadIntField(env, object, "rdpAuthIdentityMode", 0);
    cfg.rdpRestrictedAdminHash = ReadStringField(env, object, "rdpRestrictedAdminHash");

    cfg.expectedRdpCertificateFingerprintSha256 =
        ReadStringField(env, object, "expectedRdpCertificateFingerprintSha256");
    cfg.rdpAllowUntrustedRoot = ReadBoolField(env, object, "rdpAllowUntrustedRoot", false);
    cfg.rdpAllowHostMismatch = ReadBoolField(env, object, "rdpAllowHostMismatch", false);
    cfg.rdpCertificateAllowUnpinnedOnce =
        ReadBoolField(env, object, "rdpCertificateAllowUnpinnedOnce", false);
    cfg.rdpAllowStandardSecurityOnce =
        ReadBoolField(env, object, "rdpAllowStandardSecurityOnce", false);
    cfg.rdpTlsWithoutNla = ReadBoolField(env, object, "rdpTlsWithoutNla", false);
    cfg.rdpCertificateAllowTimeAnomalyOnce =
        ReadBoolField(env, object, "rdpCertificateAllowTimeAnomalyOnce", false);

    cfg.gatewayHost = ReadStringField(env, object, "gatewayHost");
    cfg.gatewayPort = ReadIntField(env, object, "gatewayPort", 443);
    cfg.rdpEndpointMode = ReadStringField(env, object, "rdpEndpointMode");
    cfg.rdpGatewayTransport = ReadStringField(env, object, "rdpGatewayTransport");
    cfg.rdpGatewayServerName = ReadStringField(env, object, "rdpGatewayServerName");
    cfg.expectedRdpGatewayCertificateFingerprintSha256 =
        ReadStringField(env, object, "expectedRdpGatewayCertificateFingerprintSha256");
    cfg.rdpGatewayAllowUntrustedRoot =
        ReadBoolField(env, object, "rdpGatewayAllowUntrustedRoot", false);
    cfg.rdpGatewayAllowHostMismatch =
        ReadBoolField(env, object, "rdpGatewayAllowHostMismatch", false);

    cfg.rdAudioEnabled = ReadBoolField(env, object, "rdAudioEnabled", true);
    cfg.rdClipboardEnabled = ReadBoolField(env, object, "rdClipboardEnabled", true);
    cfg.rdDriveName = ReadStringField(env, object, "rdDriveName");
    cfg.rdDrivePath = ReadStringField(env, object, "rdDrivePath");

    return cfg;
}

/**
 * VNC 连接配置解析。
 *
 * 通用字段（host/port/password/width/height/username...）先按 RDP 的解析器读一遍，
 * 再覆盖 VNC 专有字段；这样 ArkTS 侧两种协议共用同一份 config 对象结构。
 */
ConnectionConfig ParseVncConfig(napi_env env, napi_value object) {
    ConnectionConfig cfg = ParseRdpConfig(env, object);
    if (object == nullptr) {
        return cfg;
    }

    cfg.port = ReadIntField(env, object, "port", 5900);
    if (cfg.port <= 0) {
        cfg.port = 5900;
    }
    if (cfg.width <= 0) {
        cfg.width = 1920;
    }
    if (cfg.height <= 0) {
        cfg.height = 1080;
    }

    const std::string transport = ReadStringField(env, object, "vncTransport");
    cfg.vncTransport = transport.empty() ? "direct_tcp" : transport;

    cfg.vncGatewayHost = ReadStringField(env, object, "vncGatewayHost");
    cfg.vncGatewayPort = ReadIntField(env, object, "vncGatewayPort", 5901);
    cfg.vncGatewayPath = ReadStringField(env, object, "vncGatewayPath");
    cfg.vncServerName = ReadStringField(env, object, "vncServerName");
    cfg.vncRepeaterMode = ReadStringField(env, object, "vncRepeaterMode");
    cfg.vncRepeaterTarget = ReadStringField(env, object, "vncRepeaterTarget");

    cfg.vncTls = ReadBoolField(env, object, "vncTls", false);
    cfg.vncViewOnly = ReadBoolField(env, object, "vncViewOnly", false);
    cfg.vncClipboardEnabled = ReadBoolField(env, object, "vncClipboardEnabled", false);

    const std::string securityPolicy = ReadStringField(env, object, "vncSecurityPolicy");
    if (!securityPolicy.empty()) {
        cfg.vncSecurityPolicy = securityPolicy;
    }

    cfg.vncConnectTimeoutMs = ReadIntField(env, object, "vncConnectTimeoutMs", 10000);
    cfg.vncAuthTimeoutMs = ReadIntField(env, object, "vncAuthTimeoutMs", 15000);
    cfg.vncFirstFrameTimeoutMs = ReadIntField(env, object, "vncFirstFrameTimeoutMs", 15000);

    const std::string quality = ReadStringField(env, object, "vncImageQualityPreset");
    if (!quality.empty()) {
        cfg.vncImageQualityPreset = quality;
    }
    const std::string encoding = ReadStringField(env, object, "vncPreferredEncoding");
    if (!encoding.empty()) {
        cfg.vncPreferredEncoding = encoding;
    }
    const std::string depth = ReadStringField(env, object, "vncColorDepth");
    if (!depth.empty()) {
        cfg.vncColorDepth = depth;
    }
    cfg.vncFrameRateLimit = ReadIntField(env, object, "vncFrameRateLimit", 30);
    cfg.vncExpectedCertificateFingerprintSha256 =
        ReadStringField(env, object, "vncExpectedCertificateFingerprintSha256");

    return cfg;
}

// ============================================================
// 生命周期
// ============================================================

/**
 * 装配一个会话：分配 id / owner，挂回调，登记到全局会话表，接上渲染与输入管线，
 * 最后才发起连接。**连接本身是阻塞的**（两种协议一致），失败会立刻回滚。
 *
 * @param outRc 连接失败时带出适配器返回的错误码。
 * @return 成功返回会话上下文；失败返回 nullptr，此时上下文已被回收。
 */
std::shared_ptr<RdpSessionContext> InstallSession(
    const std::shared_ptr<ProtocolAdapter>& adapter,
    const ConnectionConfig& cfg,
    int32_t* outRc,
    const char* tag) {
    auto ctx = std::make_shared<RdpSessionContext>();
    ctx->sessionId = g_nextSessionId.fetch_add(1);
    ctx->generation = g_nextGeneration.fetch_add(1);
    ctx->ownerToken = g_nextOwnerToken.fetch_add(1);
    ctx->adapter = adapter;
    ctx->adapter->setSessionIdentity(static_cast<uint64_t>(ctx->sessionId));
    ApplySessionOwner(ctx->adapter, ctx->identity());

    // 回调只持有 weak_ptr，避免 ctx ↔ adapter 循环引用。
    std::weak_ptr<RdpSessionContext> weak = ctx;
    ctx->adapter->setVideoCallback([weak](const VideoFrame& frame) {
        if (auto alive = weak.lock()) {
            OnVideoFrame(alive, frame);
        }
    });
    ctx->adapter->setAudioCallback([weak](const AudioData& audio) {
        if (auto alive = weak.lock()) {
            OnAudioData(alive, audio);
        }
    });
    ctx->adapter->setConnectionStateCallback(
        [weak](ConnectionState state, const std::string& message) {
            if (auto alive = weak.lock()) {
                OnConnectionState(alive, state, message);
            }
        });

    InputHandler::instance().setActiveAdapter(ctx->adapter);
    Render::ActivateSharedSessionSinks(ctx->identity());

    {
        std::lock_guard<std::mutex> lock(g_sessionsMutex);
        g_sessions[ctx->sessionId] = ctx;
    }

    EmitState(ctx->sessionId, ConnectionState::CONNECTING, "connecting");
    const int rc = ctx->adapter->connect(cfg);
    if (rc != 0) {
        RDP_LOGE("%{public}s failed rc=%{public}d host=%{public}s", tag, rc, cfg.host.c_str());
        CloseSession(ctx);
        EraseSession(ctx->sessionId);
        if (outRc != nullptr) {
            *outRc = rc;
        }
        return nullptr;
    }
    return ctx;
}

/** rdpConnect(config: object): number — 成功返回 >0 的 sessionId，失败返回负错误码。 */
napi_value NapiRdpConnect(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    ConnectionConfig cfg = ParseRdpConfig(env, argc >= 1 ? args[0] : nullptr);
    if (cfg.host.empty()) {
        RDP_LOGE("rdpConnect rejected: empty host");
        return MakeInt(env, -1);
    }

    int32_t rc = 0;
    auto ctx = InstallSession(std::make_shared<FreeRdpAdapter>(), cfg, &rc, "rdpConnect");
    if (!ctx) {
        return MakeInt(env, rc);
    }
    RDP_LOGI("rdpConnect ok session=%{public}d host=%{public}s %{public}dx%{public}d",
             ctx->sessionId, cfg.host.c_str(), cfg.width, cfg.height);
    return MakeInt(env, ctx->sessionId);
}

/**
 * vncConnect(config: object): number — 成功返回 >0 的 sessionId，失败返回负错误码。
 *
 * 与 rdpConnect 完全对称：后续的渲染绑定、输入、剪贴板、光标 NAPI 都只认
 * sessionId，因此 ArkTS 侧可以复用同一套远程桌面宿主逻辑。
 */
napi_value NapiVncConnect(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    ConnectionConfig cfg = ParseVncConfig(env, argc >= 1 ? args[0] : nullptr);
    if (cfg.host.empty() || cfg.port <= 0) {
        RDP_LOGE("vncConnect rejected: host=%{public}s port=%{public}d",
                 cfg.host.c_str(), cfg.port);
        return MakeInt(env, -1);
    }

    int32_t rc = 0;
    auto ctx = InstallSession(std::make_shared<VncAdapter>(), cfg, &rc, "vncConnect");
    if (!ctx) {
        return MakeInt(env, rc);
    }
    RDP_LOGI("vncConnect ok session=%{public}d host=%{public}s:%{public}d tls=%{public}d "
             "mode=%{public}s %{public}dx%{public}d",
             ctx->sessionId, cfg.host.c_str(), cfg.port, cfg.vncTls ? 1 : 0,
             cfg.vncTransport.c_str(), cfg.width, cfg.height);
    return MakeInt(env, ctx->sessionId);
}

/**
 * vncGetDisplayInfo(sessionId): object — 多显示器布局与当前显示区域。
 *
 * 服务端把多块屏幕拼接成一块 framebuffer 推送，客户端无法要求「只推某一台显示器」，
 * 因此这里返回服务端上报的各显示器矩形（ExtendedDesktopSize），由 ArkTS 侧选择后
 * 调 vncSelectDisplayRegion 本地裁剪。服务端不支持时 screens 为空数组，UI 退化为
 * 按比例切分（左半/右半/上/下）。
 */
napi_value NapiVncGetDisplayInfo(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_value out = nullptr;
    napi_create_object(env, &out);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    auto vnc = ctx && ctx->adapter
        ? std::dynamic_pointer_cast<VncAdapter>(ctx->adapter)
        : nullptr;
    SetObjBool(env, out, "ok", vnc != nullptr);
    if (!vnc) {
        napi_value empty = nullptr;
        napi_create_array_with_length(env, 0, &empty);
        napi_set_named_property(env, out, "screens", empty);
        return out;
    }
    const VncAdapter::VncDisplayInfo display = vnc->getVncDisplayInfo();
    SetObjBool(env, out, "connected", display.connected);
    SetObjBool(env, out, "layoutReported", display.layoutReported);
    SetObjInt(env, out, "desktopWidth", display.desktopWidth);
    SetObjInt(env, out, "desktopHeight", display.desktopHeight);
    SetObjInt(env, out, "viewX", display.viewX);
    SetObjInt(env, out, "viewY", display.viewY);
    SetObjInt(env, out, "viewWidth", display.viewWidth);
    SetObjInt(env, out, "viewHeight", display.viewHeight);
    napi_value screens = nullptr;
    napi_create_array_with_length(env, display.screens.size(), &screens);
    for (size_t i = 0; i < display.screens.size(); ++i) {
        const VncAdapter::VncDisplayScreen& screen = display.screens[i];
        napi_value item = nullptr;
        napi_create_object(env, &item);
        SetObjInt(env, item, "id", static_cast<int32_t>(screen.id));
        SetObjInt(env, item, "x", screen.x);
        SetObjInt(env, item, "y", screen.y);
        SetObjInt(env, item, "width", screen.width);
        SetObjInt(env, item, "height", screen.height);
        SetObjBool(env, item, "active", screen.active);
        napi_set_element(env, screens, static_cast<uint32_t>(i), item);
    }
    napi_set_named_property(env, out, "screens", screens);
    return out;
}

/**
 * vncSelectDisplayRegion(sessionId, x, y, width, height): boolean
 *
 * 把显示区域切到桌面坐标系中的某个矩形（传整块桌面即「显示全部」）。
 * 引擎会本地裁剪 + 只向服务端请求该子矩形，因此切换后带宽也随之下降。
 */
napi_value NapiVncSelectDisplayRegion(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    auto vnc = ctx && ctx->adapter
        ? std::dynamic_pointer_cast<VncAdapter>(ctx->adapter)
        : nullptr;
    if (!vnc) {
        return MakeBool(env, false);
    }
    const int32_t x = GetOptInt(env, argc >= 2 ? args[1] : nullptr, 0);
    const int32_t y = GetOptInt(env, argc >= 3 ? args[2] : nullptr, 0);
    const int32_t width = GetOptInt(env, argc >= 4 ? args[3] : nullptr, 0);
    const int32_t height = GetOptInt(env, argc >= 5 ? args[4] : nullptr, 0);
    const bool ok = vnc->selectVncDisplayRegion(x, y, width, height);
    RDP_LOGI("vncSelectDisplayRegion session=%{public}d region=%{public}d,%{public}d %{public}dx%{public}d ok=%{public}d",
             ctx->sessionId, x, y, width, height, ok ? 1 : 0);
    return MakeBool(env, ok);
}

/** rdpDisconnect(sessionId: number): void */
napi_value NapiRdpDisconnect(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const int32_t sessionId = GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0);
    if (sessionId > 0) {
        CloseSession(FindSession(sessionId));
        EraseSession(sessionId);
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/** rdpGetState(sessionId: number): number — ConnectionState 枚举值，未知会话返回 0。 */
napi_value NapiRdpGetState(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const int32_t sessionId = GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0);
    auto ctx = FindSession(sessionId);
    if (!ctx || !ctx->adapter) {
        return MakeInt(env, static_cast<int32_t>(ConnectionState::DISCONNECTED));
    }
    return MakeInt(env, static_cast<int32_t>(ctx->adapter->getState()));
}

/** rdpBindRenderer(sessionId: number, rendererHandle: number): boolean */
napi_value NapiRdpBindRenderer(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const int32_t sessionId = GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0);
    const int64_t handle = GetOptInt64(env, argc >= 2 ? args[1] : nullptr, 0);
    auto ctx = FindSession(sessionId);
    if (!ctx || handle == 0) {
        return MakeBool(env, false);
    }
    // 顺序有强约束：
    //   1) Activate 提交 owner（ready_ = true），否则下一步的租约校验会失败；
    //   2) SetActiveRenderer 在租约保护下把渲染器绑定到该 owner；
    //   3) 再次 Activate 把 owner 重新发布到已就位的渲染器上。
    (void)Render::ActivateSharedSessionSinks(ctx->identity());
    const bool bound = RendererNapi::SetActiveRenderer(handle, ctx->identity());
    if (bound) {
        (void)Render::ActivateSharedSessionSinks(ctx->identity());
    }
    RDP_LOGI("rdpBindRenderer session=%{public}d handle=%{public}lld ok=%{public}d",
             sessionId, static_cast<long long>(handle), bound ? 1 : 0);
    return MakeBool(env, bound);
}

// ============================================================
// 输入：直接投递到会话适配器
// ============================================================

/** rdpSendKey(sessionId: number, scancode: number, pressed: boolean): void */
napi_value NapiRdpSendKey(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (ctx && ctx->adapter) {
        const uint32_t scancode =
            static_cast<uint32_t>(GetOptInt(env, argc >= 2 ? args[1] : nullptr, 0));
        const bool pressed = GetOptBool(env, argc >= 3 ? args[2] : nullptr, false);
        ctx->adapter->sendKey(scancode, pressed);
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/** rdpSendKeyEvents(sessionId: number, events: {keyCode, pressed}[]): number */
napi_value NapiRdpSendKeyEvents(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter || argc < 2 || args[1] == nullptr) {
        return MakeInt(env, 0);
    }

    bool isArray = false;
    napi_is_array(env, args[1], &isArray);
    if (!isArray) {
        return MakeInt(env, 0);
    }
    uint32_t length = 0;
    napi_get_array_length(env, args[1], &length);
    std::vector<RemoteKeyEvent> events;
    events.reserve(length);
    for (uint32_t i = 0; i < length; ++i) {
        napi_value element = nullptr;
        if (napi_get_element(env, args[1], i, &element) != napi_ok || element == nullptr) {
            continue;
        }
        RemoteKeyEvent event;
        event.keyCode = static_cast<uint32_t>(ReadIntField(env, element, "keyCode", 0));
        event.pressed = ReadBoolField(env, element, "pressed", false);
        events.push_back(event);
    }
    return MakeInt(env, ctx->adapter->sendKeyEvents(events) ? 1 : 0);
}

/** rdpSendMouse(sessionId, x, y, button, pressed): void */
napi_value NapiRdpSendMouse(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (ctx && ctx->adapter) {
        const int x = GetOptInt(env, argc >= 2 ? args[1] : nullptr, 0);
        const int y = GetOptInt(env, argc >= 3 ? args[2] : nullptr, 0);
        const int buttonRaw = GetOptInt(env, argc >= 4 ? args[3] : nullptr, 0);
        const bool pressed = GetOptBool(env, argc >= 5 ? args[4] : nullptr, false);
        MouseButton button = MouseButton::LEFT;
        if (buttonRaw == 1) {
            button = MouseButton::MIDDLE;
        } else if (buttonRaw == 2) {
            button = MouseButton::RIGHT;
        } else if (buttonRaw < 0) {
            // 负数：仅移动指针（不携带按键状态），供 hover / 拖拽过程中的移动使用。
            // FreeRdpAdapter::sendMouse 对 buttonValue < 0 走 PTR_FLAGS_MOVE 分支。
            button = static_cast<MouseButton>(-1);
        }
        ctx->adapter->sendMouse(x, y, button, pressed);
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/** rdpSendMouseWheel(sessionId, x, y, delta): void */
napi_value NapiRdpSendMouseWheel(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (ctx && ctx->adapter) {
        const int x = GetOptInt(env, argc >= 2 ? args[1] : nullptr, 0);
        const int y = GetOptInt(env, argc >= 3 ? args[2] : nullptr, 0);
        const int delta = GetOptInt(env, argc >= 4 ? args[3] : nullptr, 0);
        ctx->adapter->sendMouseWheel(x, y, delta);
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/** rdpSendText(sessionId, text): void */
napi_value NapiRdpSendText(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (ctx && ctx->adapter) {
        ctx->adapter->sendText(GetOptString(env, argc >= 2 ? args[1] : nullptr));
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/** rdpRequestFrameRefresh(sessionId): void — 后台恢复前台时请求关键帧。 */
napi_value NapiRdpRequestFrameRefresh(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (ctx && ctx->adapter) {
        ctx->adapter->requestFrameRefresh();
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/** rdpAckInputGeometry(sessionId, epoch, width, height): boolean */
napi_value NapiRdpAckInputGeometry(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter) {
        return MakeBool(env, false);
    }
    const uint64_t epoch = static_cast<uint64_t>(GetOptInt64(env, args[1], 0));
    const int width = GetOptInt(env, args[2], 0);
    const int height = GetOptInt(env, args[3], 0);
    return MakeBool(env, ctx->adapter->acknowledgeRdpInputGeometry(epoch, width, height));
}

} // namespace

namespace {

// ============================================================
// 剪贴板 / 音频开关
// ============================================================

/** rdpSetClipboardText(sessionId, text): number */
napi_value NapiRdpSetClipboardText(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter) {
        return MakeInt(env, -1);
    }
    const std::string text = GetOptString(env, argc >= 2 ? args[1] : nullptr);
    // VNC 的剪贴板是纯字节通道（UTF-8 / latin-1 回退由 RFB 引擎负责），
    // 没有 RDP 那套 CLIPRDR 的 UNICODE 格式协商，直接推字节。
    if (IsVncAdapter(ctx->adapter)) {
        ctx->adapter->sendClipboardData(
            reinterpret_cast<const uint8_t*>(text.data()),
            static_cast<uint32_t>(text.size()));
        return MakeInt(env, 0);
    }
    ctx->adapter->setClipboardText(text);
    return MakeInt(env, 0);
}

/** rdpSetClipboardFiles(sessionId, paths: string[]): boolean */
napi_value NapiRdpSetClipboardFiles(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter || argc < 2 || args[1] == nullptr) {
        return MakeBool(env, false);
    }
    bool isArray = false;
    napi_is_array(env, args[1], &isArray);
    if (!isArray) {
        return MakeBool(env, false);
    }
    uint32_t length = 0;
    napi_get_array_length(env, args[1], &length);
    std::vector<std::string> paths;
    paths.reserve(length);
    for (uint32_t i = 0; i < length; ++i) {
        napi_value element = nullptr;
        if (napi_get_element(env, args[1], i, &element) == napi_ok) {
            const std::string path = GetOptString(env, element);
            if (!path.empty()) {
                paths.push_back(path);
            }
        }
    }
    return MakeBool(env, ctx->adapter->setClipboardFiles(paths));
}

/** rdpGetClipboardText(sessionId): string */
napi_value NapiRdpGetClipboardText(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter) {
        return MakeString(env, "");
    }
    return MakeString(env, ctx->adapter->getClipboardText());
}

/**
 * rdpSetClipboardBytes(sessionId, bytes): number
 *
 * VNC 专用：把「已按服务端字符集编码好的字节」原样写入 RFB ClientCutText。
 * 字符集转换（UTF-8 / GB18030）在 ArkTS 侧完成，本层不做任何编码假设。
 */
napi_value NapiRdpSetClipboardBytes(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter || argc < 2 || args[1] == nullptr) {
        return MakeInt(env, -1);
    }
    bool isTypedArray = false;
    if (napi_is_typedarray(env, args[1], &isTypedArray) != napi_ok || !isTypedArray) {
        return MakeInt(env, -1);
    }
    napi_typedarray_type type = napi_uint8_array;
    size_t length = 0;
    void* data = nullptr;
    napi_value arrayBuffer = nullptr;
    size_t byteOffset = 0;
    if (napi_get_typedarray_info(env, args[1], &type, &length, &data, &arrayBuffer,
                                &byteOffset) != napi_ok ||
        type != napi_uint8_array || data == nullptr) {
        return MakeInt(env, -1);
    }
    ctx->adapter->sendClipboardData(static_cast<const uint8_t*>(data),
                                    static_cast<uint32_t>(length));
    return MakeInt(env, 0);
}

/**
 * rdpGetClipboardBytes(sessionId): Uint8Array
 *
 * VNC 专用：把远端剪贴板负载按原始字节返回。负载可能不是合法 UTF-8
 * （服务端使用 GB18030 时），因此不能在 napi 边界用 napi_create_string_utf8
 * 输出，否则中文会直接变成乱码。
 */
napi_value NapiRdpGetClipboardBytes(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    const std::string raw =
        (ctx && ctx->adapter) ? ctx->adapter->getClipboardText() : std::string();
    napi_value buffer = nullptr;
    void* bufferData = nullptr;
    if (napi_create_arraybuffer(env, raw.size(), &bufferData, &buffer) != napi_ok) {
        return MakeInt(env, -1);
    }
    if (!raw.empty() && bufferData != nullptr) {
        std::memcpy(bufferData, raw.data(), raw.size());
    }
    napi_value out = nullptr;
    if (napi_create_typedarray(env, napi_uint8_array, raw.size(), buffer, 0, &out) != napi_ok) {
        return MakeInt(env, -1);
    }
    return out;
}

/** rdpSetClipboardEnabled(sessionId, enabled): boolean */
napi_value NapiRdpSetClipboardEnabled(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter) {
        return MakeBool(env, false);
    }
    const bool enabled = GetOptBool(env, argc >= 2 ? args[1] : nullptr, false);
    return MakeBool(env, ctx->adapter->setSessionClipboardEnabled(enabled));
}

/** rdpSetAudioMuted(muted): boolean — 全局活动音频会话。 */
napi_value NapiRdpSetAudioMuted(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    AudioPlayerNapi::SetActiveAudioMuted(GetOptBool(env, argc >= 1 ? args[0] : nullptr, false));
    return MakeBool(env, true);
}

/** rdpGetAudioMuted(): boolean */
napi_value NapiRdpGetAudioMuted(napi_env env, napi_callback_info info) {
    (void)info;
    return MakeBool(env, AudioPlayerNapi::IsActiveAudioMuted());
}

// ============================================================
// 证书预检 / 渲染统计 / 显示布局 / 远端光标
// ============================================================

/** rdpProbeCertificate(host: string, port: number, serverName?: string): object */
napi_value NapiRdpProbeCertificate(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    const std::string host = GetOptString(env, argc >= 1 ? args[0] : nullptr);
    const int port = GetOptInt(env, argc >= 2 ? args[1] : nullptr, 3389);
    const std::string serverName = GetOptString(env, argc >= 3 ? args[2] : nullptr);

    FreeRdpAdapter probe; // 仅使用无会话状态的探测入口
    const RdpCertificateInfo result = probe.probeRdpCertificate(host, port, serverName, {});

    napi_value out = nullptr;
    napi_create_object(env, &out);
    SetObjBool(env, out, "ok", result.ok);
    SetObjString(env, out, "host", result.host);
    SetObjInt(env, out, "port", result.port);
    SetObjString(env, out, "serverName", result.serverName);
    SetObjString(env, out, "commonName", result.commonName);
    SetObjString(env, out, "subject", result.subject);
    SetObjString(env, out, "issuer", result.issuer);
    SetObjString(env, out, "fingerprintSha256", result.fingerprintSha256);
    SetObjInt64(env, out, "notBeforeMs", result.notBeforeMs);
    SetObjInt64(env, out, "notAfterMs", result.notAfterMs);
    SetObjInt(env, out, "flags", result.flags);
    SetObjBool(env, out, "rootTrusted", result.rootTrusted);
    SetObjBool(env, out, "hostMismatch", result.hostMismatch);
    SetObjInt(env, out, "errorCode", result.errorCode);
    SetObjString(env, out, "errorMessage", result.errorMessage);
    SetObjString(env, out, "preflightStatus", result.preflightStatus);

    napi_value riskFlags = nullptr;
    napi_create_array_with_length(env, result.riskFlags.size(), &riskFlags);
    for (size_t i = 0; i < result.riskFlags.size(); ++i) {
        napi_set_element(env, riskFlags, static_cast<uint32_t>(i),
                         MakeString(env, result.riskFlags[i]));
    }
    napi_set_named_property(env, out, "riskFlags", riskFlags);
    return out;
}

/**
 * vncProbeCertificate(host, port, serverName?, timeoutMs?): object
 *
 * 只做 TCP 连接 + 立即 TLS 握手，不会发送任何 RFB / Repeater 字节，
 * 因此可以像 rdpProbeCertificate 一样在 JS 线程同步等待结果。
 */
napi_value NapiVncProbeCertificate(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    VncCertificateProbeConfig probe;
    probe.host = GetOptString(env, argc >= 1 ? args[0] : nullptr);
    probe.port = GetOptInt(env, argc >= 2 ? args[1] : nullptr, 5900);
    probe.serverName = GetOptString(env, argc >= 3 ? args[2] : nullptr);
    probe.timeoutMs = GetOptInt(env, argc >= 4 ? args[3] : nullptr, 10000);
    if (probe.port <= 0) {
        probe.port = 5900;
    }
    if (probe.timeoutMs <= 0) {
        probe.timeoutMs = 10000;
    }
    if (probe.serverName.empty()) {
        probe.serverName = probe.host;
    }

    const VncCertificateInfo result = probeVncCertificate(probe);

    napi_value out = nullptr;
    napi_create_object(env, &out);
    SetObjBool(env, out, "ok", result.ok);
    SetObjString(env, out, "host", result.host);
    SetObjInt(env, out, "port", result.port);
    SetObjString(env, out, "serverName", result.serverName);
    SetObjString(env, out, "fingerprintSha256", result.fingerprintSha256);
    SetObjString(env, out, "commonName", result.commonName);
    SetObjString(env, out, "subject", result.subject);
    SetObjString(env, out, "issuer", result.issuer);
    SetObjInt64(env, out, "notBeforeMs", result.notBeforeMs);
    SetObjInt64(env, out, "notAfterMs", result.notAfterMs);
    SetObjBool(env, out, "rootTrusted", result.rootTrusted);
    SetObjBool(env, out, "hostMismatch", result.hostMismatch);
    SetObjString(env, out, "tlsVersion", result.tlsVersion);
    SetObjString(env, out, "cipherCategory", result.cipherCategory);
    SetObjInt(env, out, "errorCode", result.errorCode);
    SetObjString(env, out, "errorCategory", vncCertificateProbeErrorCategory(result.errorCode));
    SetObjString(env, out, "errorMessage", result.errorMessage);
    return out;
}

/** rdpGetRenderStats(sessionId): object */
napi_value NapiRdpGetRenderStats(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));

    RdpRenderStats stats;
    if (ctx && ctx->adapter) {
        stats = ctx->adapter->getRdpRenderStats();
    }
    napi_value out = nullptr;
    napi_create_object(env, &out);
    SetObjInt(env, out, "paintCount", stats.paintCount);
    SetObjInt(env, out, "renderedPaintCount", stats.renderedPaintCount);
    SetObjInt64(env, out, "firstPaintMs", stats.firstPaintMs);
    SetObjInt64(env, out, "lastPaintMs", stats.lastPaintMs);
    SetObjInt64(env, out, "lastRemoteUpdateAgeMs", stats.lastRemoteUpdateAgeMs);
    SetObjInt64(env, out, "eventLoopAgeMs", stats.eventLoopAgeMs);
    SetObjInt64(env, out, "eventLoopBlockMaxUs", stats.eventLoopBlockMaxUs);
    SetObjInt64(env, out, "lastInputPostAgeMs", stats.lastInputPostAgeMs);
    SetObjInt64(env, out, "eventLoopTicks", static_cast<int64_t>(stats.eventLoopTicks));
    SetObjInt64(env, out, "networkCheckCount", static_cast<int64_t>(stats.networkCheckCount));
    SetObjInt64(env, out, "networkCheckFailures",
                static_cast<int64_t>(stats.networkCheckFailures));
    SetObjInt64(env, out, "inputPostFailures", static_cast<int64_t>(stats.inputPostFailures));
    SetObjInt(env, out, "lastRenderResult", stats.lastRenderResult);
    SetObjInt(env, out, "skippedPaintCount", stats.skippedPaintCount);
    SetObjInt(env, out, "slowRenderCount", stats.slowRenderCount);
    SetObjInt64(env, out, "lastRenderCostUs", stats.lastRenderCostUs);
    SetObjInt64(env, out, "lastRenderBytes", static_cast<int64_t>(stats.lastRenderBytes));
    SetObjInt64(env, out, "invalidEvents", static_cast<int64_t>(stats.invalidEvents));
    SetObjInt64(env, out, "invalidPixels", static_cast<int64_t>(stats.invalidPixels));
    SetObjInt64(env, out, "copiedBytes", static_cast<int64_t>(stats.copiedBytes));
    SetObjInt64(env, out, "presentationRejected",
                static_cast<int64_t>(stats.presentationRejected));
    SetObjInt64(env, out, "generationRejections",
                static_cast<int64_t>(stats.generationRejections));
    SetObjInt64(env, out, "callbackP95Us", stats.callbackP95Us);
    SetObjInt64(env, out, "uploadP95Us", stats.uploadP95Us);
    SetObjInt64(env, out, "drawP95Us", stats.drawP95Us);
    SetObjInt64(env, out, "swapP95Us", stats.swapP95Us);
    SetObjInt(env, out, "desktopWidth", stats.desktopWidth);
    SetObjInt(env, out, "desktopHeight", stats.desktopHeight);
    SetObjInt64(env, out, "graphicsEpoch", static_cast<int64_t>(stats.graphicsEpoch));
    SetObjInt64(env, out, "desktopResizeCount",
                static_cast<int64_t>(stats.desktopResizeCount));
    SetObjBool(env, out, "desktopResizeInProgress", stats.desktopResizeInProgress);
    SetObjBool(env, out, "gfxChannelConnected", stats.gfxChannelConnected);
    SetObjBool(env, out, "displayControlReady", stats.displayControlReady);
    SetObjInt(env, out, "displayRequestedWidth", stats.displayRequestedWidth);
    SetObjInt(env, out, "displayRequestedHeight", stats.displayRequestedHeight);
    SetObjInt(env, out, "displayEffectiveWidth", stats.displayEffectiveWidth);
    SetObjInt(env, out, "displayEffectiveHeight", stats.displayEffectiveHeight);
    SetObjBool(env, out, "displayLayoutPending", stats.displayLayoutPending);
    SetObjBool(env, out, "displayLayoutInFlight", stats.displayLayoutInFlight);
    SetObjString(env, out, "displayLastResult", stats.displayLastResult);
    SetObjBool(env, out, "inputGeometryReady", stats.inputGeometryReady);
    SetObjInt64(env, out, "inputGeometryAcknowledgedEpoch",
                static_cast<int64_t>(stats.inputGeometryAcknowledgedEpoch));
    SetObjInt(env, out, "inputQueueDepth", stats.inputQueueDepth);
    SetObjInt64(env, out, "inputTextUnits", stats.inputTextUnits);
    SetObjString(env, out, "graphicsMode", stats.graphicsMode);
    // 性能监视悬浮面板需要的队列 / 送显 / 停滞后端计数
    SetObjInt64(env, out, "queueP95Us", stats.queueP95Us);
    SetObjInt64(env, out, "pumpReplaced", static_cast<int64_t>(stats.pumpReplaced));
    SetObjInt64(env, out, "pumpRejected", static_cast<int64_t>(stats.pumpRejected));
    SetObjInt64(env, out, "presentationWindowSamples",
                static_cast<int64_t>(stats.presentationWindowSamples));
    SetObjBool(env, out, "displayControlDisabled", stats.displayControlDisabled);
    return out;
}

/** rdpRequestDisplayLayout(sessionId, width, height, opts?): object */
napi_value NapiRdpRequestDisplayLayout(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));

    RdpDisplayLayoutResult result;
    result.accepted = false;
    result.code = "E-RDP-NO-SESSION";
    result.message = "no active RDP session";
    if (ctx && ctx->adapter) {
        RdpDisplayLayoutRequest request;
        request.width = GetOptInt(env, argc >= 2 ? args[1] : nullptr, 0);
        request.height = GetOptInt(env, argc >= 3 ? args[2] : nullptr, 0);
        // 动态分辨率是 RDP 的显示控制通道能力；VNC 只支持请求式帧刷新，
        // 尺寸变更必须由远端发起，这里明确拒绝而不是静默返回 RDP 的错误码。
        if (auto rdp = AsRdpAdapter(ctx->adapter)) {
            result = rdp->requestDisplayLayout(request);
        } else {
            result.code = "E-RDP-NOT-SUPPORTED";
            result.message = "display layout control is RDP-only";
        }
    }
    napi_value out = nullptr;
    napi_create_object(env, &out);
    SetObjBool(env, out, "accepted", result.accepted);
    SetObjString(env, out, "code", result.code);
    SetObjString(env, out, "message", result.message);
    return out;
}

/** rdpCancelDisplayLayout(sessionId): boolean */
napi_value NapiRdpCancelDisplayLayout(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    if (!ctx || !ctx->adapter) {
        return MakeBool(env, false);
    }
    if (auto rdp = AsRdpAdapter(ctx->adapter)) {
        return MakeBool(env, rdp->cancelDisplayLayout());
    }
    return MakeBool(env, false);
}

/** rdpGetRemoteCursor(sessionId, includePixels): object */
napi_value NapiRdpGetRemoteCursor(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto ctx = FindSession(GetOptInt(env, argc >= 1 ? args[0] : nullptr, 0));
    const bool includePixels = GetOptBool(env, argc >= 2 ? args[1] : nullptr, false);

    RemoteCursorSnapshot snapshot;
    if (ctx && ctx->adapter) {
        snapshot = ctx->adapter->getRemoteCursorSnapshot(includePixels);
    }
    napi_value out = nullptr;
    napi_create_object(env, &out);
    SetObjInt64(env, out, "sessionId", static_cast<int64_t>(snapshot.sessionId));
    SetObjInt64(env, out, "generation", static_cast<int64_t>(snapshot.generation));
    SetObjString(env, out, "protocol", snapshot.protocol);
    SetObjInt64(env, out, "shapeId", static_cast<int64_t>(snapshot.shapeId));
    SetObjString(env, out, "shapeSource", snapshot.shapeSource);
    SetObjInt(env, out, "x", snapshot.x);
    SetObjInt(env, out, "y", snapshot.y);
    SetObjInt(env, out, "width", snapshot.width);
    SetObjInt(env, out, "height", snapshot.height);
    SetObjInt(env, out, "hotX", snapshot.hotX);
    SetObjInt(env, out, "hotY", snapshot.hotY);
    SetObjBool(env, out, "fallbackShape", snapshot.fallbackShape);
    SetObjBool(env, out, "protocolShapeAvailable", snapshot.protocolShapeAvailable);
    SetObjBool(env, out, "legacyVncCursorBootstrap", snapshot.legacyVncCursorBootstrap);
    SetObjBool(env, out, "visible", snapshot.visible);
    SetObjBool(env, out, "positionAvailable", snapshot.positionAvailable);
    SetObjInt64(env, out, "shapeRevision", static_cast<int64_t>(snapshot.shapeRevision));
    SetObjInt64(env, out, "positionRevision", static_cast<int64_t>(snapshot.positionRevision));
    SetObjInt64(env, out, "visibilityRevision",
                static_cast<int64_t>(snapshot.visibilityRevision));

    napi_value rgba = nullptr;
    void* raw = nullptr;
    if (napi_create_arraybuffer(env, snapshot.rgba.size(), &raw, &rgba) == napi_ok &&
        raw != nullptr && !snapshot.rgba.empty()) {
        std::memcpy(raw, snapshot.rgba.data(), snapshot.rgba.size());
    }
    if (rgba == nullptr) {
        napi_create_arraybuffer(env, 0, nullptr, &rgba);
    }
    napi_value typed = nullptr;
    napi_create_typedarray(env, napi_uint8_array, snapshot.rgba.size(), rgba, 0, &typed);
    napi_set_named_property(env, out, "rgba", typed);
    return out;
}

// ============================================================
// 连接状态事件订阅
// ============================================================

void StateTsfnFinalize(napi_env /*env*/, void* /*data*/, void* /*hint*/) {}

/** rdpSetEventCallback(cb: (sessionId, state, message) => void): boolean */
napi_value NapiRdpSetEventCallback(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (g_stateTsfn.load(std::memory_order_acquire) != nullptr) {
        // 每次页面生命周期只注册一次；重复注册是无害的幂等调用。
        return MakeBool(env, true);
    }
    if (argc < 1 || IsNullOrUndefined(env, args[0])) {
        return MakeBool(env, false);
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, args[0], &type) != napi_ok || type != napi_function) {
        return MakeBool(env, false);
    }

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "QuickRdpStateCallback", NAPI_AUTO_LENGTH, &resourceName);
    napi_threadsafe_function tsfn = nullptr;
    const napi_status status = napi_create_threadsafe_function(
        env, args[0], nullptr, resourceName, 0, 1, nullptr, StateTsfnFinalize, nullptr,
        CallJsStateCallback, &tsfn);
    if (status != napi_ok || tsfn == nullptr) {
        RDP_LOGE("rdpSetEventCallback: create tsfn failed status=%{public}d",
                 static_cast<int>(status));
        return MakeBool(env, false);
    }
    g_stateTsfn.store(tsfn, std::memory_order_release);
    RDP_LOGI("rdpSetEventCallback registered");
    return MakeBool(env, true);
}

/** rdpClearEventCallback(): void — 页面销毁时释放事件通道。 */
napi_value NapiRdpClearEventCallback(napi_env env, napi_callback_info info) {
    (void)info;
    napi_threadsafe_function tsfn = g_stateTsfn.exchange(nullptr, std::memory_order_acq_rel);
    if (tsfn != nullptr) {
        napi_release_threadsafe_function(tsfn, napi_tsfn_release);
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

} // namespace

// ============================================================
// 模块导出
// ============================================================

namespace RdpNapi {

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"rdpConnect", nullptr, NapiRdpConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"vncConnect", nullptr, NapiVncConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"vncProbeCertificate", nullptr, NapiVncProbeCertificate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"vncGetDisplayInfo", nullptr, NapiVncGetDisplayInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"vncSelectDisplayRegion", nullptr, NapiVncSelectDisplayRegion, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpDisconnect", nullptr, NapiRdpDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpGetState", nullptr, NapiRdpGetState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpBindRenderer", nullptr, NapiRdpBindRenderer, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSendKey", nullptr, NapiRdpSendKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSendKeyEvents", nullptr, NapiRdpSendKeyEvents, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSendMouse", nullptr, NapiRdpSendMouse, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSendMouseWheel", nullptr, NapiRdpSendMouseWheel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSendText", nullptr, NapiRdpSendText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpRequestFrameRefresh", nullptr, NapiRdpRequestFrameRefresh, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpAckInputGeometry", nullptr, NapiRdpAckInputGeometry, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSetClipboardText", nullptr, NapiRdpSetClipboardText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSetClipboardFiles", nullptr, NapiRdpSetClipboardFiles, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpGetClipboardText", nullptr, NapiRdpGetClipboardText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSetClipboardBytes", nullptr, NapiRdpSetClipboardBytes, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpGetClipboardBytes", nullptr, NapiRdpGetClipboardBytes, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSetClipboardEnabled", nullptr, NapiRdpSetClipboardEnabled, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSetAudioMuted", nullptr, NapiRdpSetAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpGetAudioMuted", nullptr, NapiRdpGetAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpProbeCertificate", nullptr, NapiRdpProbeCertificate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpGetRenderStats", nullptr, NapiRdpGetRenderStats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpRequestDisplayLayout", nullptr, NapiRdpRequestDisplayLayout, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpCancelDisplayLayout", nullptr, NapiRdpCancelDisplayLayout, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpGetRemoteCursor", nullptr, NapiRdpGetRemoteCursor, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpSetEventCallback", nullptr, NapiRdpSetEventCallback, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rdpClearEventCallback", nullptr, NapiRdpClearEventCallback, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

} // namespace RdpNapi


