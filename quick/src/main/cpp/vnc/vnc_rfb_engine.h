/**
 * vnc_rfb_engine.h - isolated RFB client engine for VNC sessions.
 */
#ifndef VNC_RFB_ENGINE_H
#define VNC_RFB_ENGINE_H

#include "extensions/protocol_adapter.h"
#include "vnc_cursor_protocol.h"
#include "vnc_rfb_protocol.h"
#include "vnc_transport.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

class VncRfbEngine : public std::enable_shared_from_this<VncRfbEngine> {
public:
    using StateCallback = std::function<void(ConnectionState, const std::string&)>;
    using CursorCallback =
        std::function<void(const VncCursorProtocol::DecodedCursor&)>;

    VncRfbEngine(const ConnectionConfig& config, VideoFrameCallback frameCallback,
                 StateCallback stateCallback, CursorCallback cursorCallback,
                 uint64_t networkGeneration = 0);
    ~VncRfbEngine();

    VncRfbEngine(const VncRfbEngine&) = delete;
    VncRfbEngine& operator=(const VncRfbEngine&) = delete;

    int start();
    void stop();
    // Request stop and join only when the worker reaches its done fence.
    // Returns false on the bounded timeout; the caller must retain ownership
    // and hand the engine to deferStopAndJoin rather than destroying it.
    bool stopWithin(std::chrono::milliseconds timeout);
    void requestStop();
    void waitForWorkerDone();
    void joinAfterWorkerDone();
    bool workerDoneForDeferredJoin() const;
    bool isWorkerThread() const;
    static void deferStopAndJoin(std::unique_ptr<VncRfbEngine> engine);
    static void deferStopAndJoin(std::shared_ptr<VncRfbEngine> engine);
    // The reaper is an app-scope owner. Draining never extends its supplied
    // budget; shutdown additionally closes the owner after the worker done
    // fence is observed. A false result retains the queue for a later call.
    static bool drainDeferredJoinsWithin(std::chrono::milliseconds timeout);
    static bool shutdownDeferredJoinsWithin(std::chrono::milliseconds timeout);
    static std::size_t deferredJoinRemaining();
    ConnectionState state() const;
    bool keepsLocalCursorDuringBootstrap() const;
    void sendKey(uint32_t keyCode, bool pressed);
    void sendMouse(int x, int y, MouseButton button, bool pressed);
    void sendMouseWheel(int x, int y, int delta);
    void sendText(const std::string& text);
    void sendClipboard(const uint8_t* data, uint32_t len);
    std::string clipboardText() const;
    bool clipboardReady() const;
    void requestFrameRefresh();

    // 多显示器：服务端把多块屏幕拼接成一块 framebuffer 推送，客户端无法让服务端
    // 「只推某一台显示器」；能做的只有本地裁剪 + 只请求子矩形。以下接口用于列出
    // 服务端上报的各显示器矩形，并切换当前显示区域。
    struct RemoteScreenInfo {
        uint32_t id = 0;
        int x = 0;
        int y = 0;
        int width = 0;
        int height = 0;
        bool active = false;
    };
    // 服务端桌面整块尺寸（拼接后的 framebuffer）。
    void desktopSize(int& width, int& height) const;
    // 当前显示区域（桌面坐标系）；未裁剪时等于整块桌面。
    void viewRegion(int& x, int& y, int& width, int& height) const;
    // 切换显示区域（桌面坐标，自动夹取到桌面内）。返回 false 表示尺寸未就绪或参数非法。
    bool setViewRegion(int x, int y, int width, int height);
    // 服务端上报的显示器布局；空表示服务端未支持 ExtendedDesktopSize。
    std::vector<RemoteScreenInfo> screens() const;
    bool extendedDesktopSizeReported() const;

    // 性能监视采样：worker 线程累加原子计数，UI 线程按秒读取。
    struct PerfSnapshot {
        int width = 0;
        int height = 0;
        int encoding = 0;
        uint64_t emittedFrames = 0;
        uint64_t framebufferUpdates = 0;
        uint64_t serverMessages = 0;
        uint64_t timeouts = 0;
        uint64_t inputWriteFailures = 0;
        int64_t lastFrameAtMs = 0;
    };
    PerfSnapshot perfSnapshot() const;

#if defined(RDP_NATIVE_CALLBACK_TESTING)
    // Initializes only test fixture bytes, then invokes production emitFrame.
    bool invokeFrameCallbackForTesting(const VideoFrame& frame);
    int startWorkerForTesting(std::function<void()> callback);
    void setStopObserverForTesting(std::function<void()> observer);
    void emitStateForTesting(ConnectionState state,
                             const std::string& message);
    static uint32_t keySymForHarmonyCodeForTesting(uint32_t keyCode);
#endif

private:
    void run();
    bool handshake(std::string& error);
    bool negotiateVersion(std::string& error);
    bool negotiateSecurity(std::string& error);
    bool authenticateVncPassword(std::string& error);
    bool sendClientInit(std::string& error);
    bool initializeServer(std::string& error);
    bool sendPixelFormatAndEncodings(std::string& error);
    bool sendFramebufferUpdateRequest(bool incremental, std::string& error);
    bool receiveLoop(std::string& error);
    bool receiveFramebufferUpdate(bool& requestPipelined, std::string& error);
    bool receiveRawRectangle(int x, int y, int width, int height, std::string& error);
    bool receiveCopyRectangle(int x, int y, int width, int height, std::string& error);
    bool receiveZrleRectangle(int x, int y, int width, int height,
                              bool pipelineNextRequest, bool& requestPipelined,
                              std::string& error);
    bool receiveCursorRectangle(int hotX, int hotY, int width, int height,
                                std::string& error);
    bool receiveDesktopSize(int width, int height, std::string& error);
    bool receiveExtendedDesktopSize(int screenCount, int status,
                                    std::string& error);
    void currentView(int& x, int& y, int& width, int& height) const;
    void clampViewToDesktop(int width, int height);
    bool receiveServerCutText(std::string& error);
    bool readReason(std::string& reason, std::string& error);
    bool readU8(uint8_t& value, int timeoutMs, std::string& error);
    bool readU16(uint16_t& value, int timeoutMs, std::string& error);
    bool readU32(uint32_t& value, int timeoutMs, std::string& error);
    bool readI32(int32_t& value, int timeoutMs, std::string& error);
    bool readBytes(uint8_t* data, size_t size, int timeoutMs, std::string& error);
    bool writeBytes(const uint8_t* data, size_t size, std::string& error);
    bool writeU16(uint16_t value, std::string& error);
    bool writeU32(uint32_t value, std::string& error);
    bool writeI32(int32_t value, std::string& error);
    void emitFrame(int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight);
    bool validRectangle(int x, int y, int width, int height) const;
    bool resizeFramebuffer(int width, int height, std::string& error);
    uint32_t decodePixel(const uint8_t* data) const;
    static uint32_t keySymForHarmonyCode(uint32_t keyCode);
    static uint8_t reverseBits(uint8_t value);
    static bool isTimeout(const std::string& error);
    bool networkGenerationInvalidated() const;
    void releaseCallbacks();
    void setState(ConnectionState state, const std::string& message);
    void clearSensitiveConfig();

    ConnectionConfig config_;
    VideoFrameCallback frameCallback_;
    StateCallback stateCallback_;
    CursorCallback cursorCallback_;
    mutable std::mutex callbackMutex_;
    mutable std::mutex clipboardMutex_;
    std::string clipboardText_;
    std::atomic<bool> clipboardReady_ {false};
    std::atomic<ConnectionState> state_ {ConnectionState::DISCONNECTED};
    std::atomic<bool> stopRequested_ {false};
    uint64_t networkGeneration_ = 0;
#if defined(RDP_NATIVE_CALLBACK_TESTING)
    std::function<void()> stopObserver_;
#endif
    mutable std::mutex workerStateMutex_;
    std::condition_variable workerStateCv_;
    bool workerDone_ = true;
    std::thread worker_;
    VncTransport transport_;
    VncRfbProtocol::PixelFormat serverPixelFormat_;
    VncRfbProtocol::ZrleInflater zrleInflater_;
    std::vector<uint8_t> zrleCompressedBuffer_;
    std::vector<uint8_t> zrleDecodedBuffer_;
    std::vector<uint8_t> framebuffer_;
    int framebufferWidth_ = 0;
    int framebufferHeight_ = 0;
    // 桌面整块尺寸的原子镜像：输入/UI 线程需要用它夹取坐标（worker 线程写）。
    std::atomic<int> desktopWidth_ {0};
    std::atomic<int> desktopHeight_ {0};
    // 显示区域与显示器布局。viewWidth_ <= 0 表示未裁剪（整块桌面）。
    mutable std::mutex viewMutex_;
    int viewX_ = 0;
    int viewY_ = 0;
    int viewWidth_ = 0;
    int viewHeight_ = 0;
    std::vector<RemoteScreenInfo> screens_;
    bool extendedDesktopSizeReported_ = false;
    // 切换显示区域/桌面尺寸变化后，下一次帧请求必须是非增量的全量请求。
    std::atomic<bool> fullFramePending_ {false};
    std::atomic<bool> forceFullRequest_ {false};
    int effectiveColorDepth_ = 0;
    int buttonMask_ = 0;
    mutable std::mutex inputMutex_;
    mutable std::mutex writeMutex_;
    mutable std::mutex framebufferRequestMutex_;
    bool negotiated33_ = false;
    int negotiatedMinor_ = 3;
    std::atomic<bool> keepLocalCursorDuringBootstrap_ {true};
    int ioTimeoutMs_ = 30000;
    int idleTimeoutMs_ = 5000;
    uint64_t diagServerMessages_ = 0;
    uint64_t diagFramebufferUpdates_ = 0;
    uint64_t diagFrames_ = 0;
    uint64_t diagTimeouts_ = 0;
    int effectiveEncoding_ = VncRfbProtocol::kRawEncoding;
    std::atomic<uint64_t> lastFramebufferRequestAtMs_ {0};
    // 性能监视计数（与 diag 计数并行维护，避免改动高频诊断路径的既有类型）。
    std::atomic<uint64_t> perfEmittedFrames_ {0};
    std::atomic<uint64_t> perfFramebufferUpdates_ {0};
    std::atomic<uint64_t> perfServerMessages_ {0};
    std::atomic<uint64_t> perfTimeouts_ {0};
    std::atomic<uint64_t> perfInputWriteFailures_ {0};
    std::atomic<int64_t> perfLastFrameAtMs_ {0};
    std::atomic<int> perfWidth_ {0};
    std::atomic<int> perfHeight_ {0};
    std::atomic<int> perfEncoding_ {VncRfbProtocol::kRawEncoding};
};

#endif // VNC_RFB_ENGINE_H
