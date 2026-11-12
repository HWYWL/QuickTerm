#include "napi/native_api.h"
#include "extensions/rdp_napi.h"
#include "vnc/vnc_adapter.h"
#include "render/gl_renderer.h"
#include "render/hw_decoder.h"
#include <algorithm>
#include <cstring>
#include <string>
#include <vector>

// ── quickcore (Rust) C ABI 声明 ─────────────────────────────────────────────
// 与 rust/src/*.rs 中的 #[no_mangle] 函数对应。
typedef struct QcEventData {
    uint64_t session_id;
    int32_t event_type;
    uint8_t* data;
    size_t data_len;
} QcEventData;

typedef void (*QcEventCallback)(const QcEventData* ev, void* user_data);

extern "C" {
    const char* qcore_version();
    int32_t qcore_add(int32_t a, int32_t b);
    int32_t qcore_ssh_mfa_response(uint64_t session_id, const char* response);
    int32_t qcore_ssh_mfa_cancel(uint64_t session_id);

    int32_t qcore_ssh_probe_hosts(const char* list);

    // 凭据加密存储（AES-256-GCM）
    int32_t credential_init(const char* key_dir);
    char* credential_encrypt(const char* plaintext);
    char* credential_decrypt(const char* ciphertext);
    void credential_free(char* s);

    // SSH 密钥生成 / 解析（OpenSSH 格式，返回 JSON）
    char* qcore_ssh_key_generate(const char* comment, const char* passphrase);
    char* qcore_ssh_key_inspect(const char* private_key, const char* passphrase);
    void qcore_ssh_key_free(char* s);

    void qcore_set_event_callback(QcEventCallback cb, void* user_data);
    void qcore_free_event(QcEventData* ev);

    // quickterm (Rust) C ABI —— QuickTerm 后端桥接层
    int32_t quick_init(const char* config_dir, const char* log_dir);
    void quick_set_event_callback(void (*cb)(const uint8_t* event, int32_t event_len,
                                           const uint8_t* payload, int32_t payload_len));
    int32_t quick_create_session(const char* config_json);
    int32_t quick_create_telnet_session(const char* config_json);
    int32_t quick_create_serial_session(const char* config_json);
    char* quick_list_serial_ports();
    int32_t quick_serial_feed(const char* session_id, const uint8_t* data, int32_t len);
    void quick_free_string(char* s);
    char* quick_import_scan(const char* dir, const char* kind, const char* master_password);
    int32_t quick_write(const char* session_id, const uint8_t* data, int32_t len);
    int32_t quick_resize(const char* session_id, int32_t cols, int32_t rows);
    int32_t quick_ack_output(const char* session_id, int32_t bytes);
    int32_t quick_disconnect(const char* session_id);

    // 认证交互应答
    int32_t quick_respond_host_key(const char* request_id, int32_t accepted);
    // known_hosts 管理（主机密钥）
    char* quick_known_hosts_export();
    int32_t quick_known_hosts_replace(const char* content);
    // ZMODEM（rz/sz 终端内文件传输）
    int32_t quick_zmodem_accept_download(const char* session_id, const char* save_dir);
    int32_t quick_zmodem_accept_upload(const char* session_id, const char* files_json,
                                       const char* conflict_mode, int32_t preserve_timestamps);
    int32_t quick_zmodem_cancel(const char* session_id);
    int32_t quick_respond_ssh_auth(const char* request_id, const char* response_json);
    int32_t quick_respond_otp(const char* request_id, const char* responses_json);

    // SFTP（结果通过 quick-sftp-* 事件返回）
    int32_t quick_sftp_home(const char* session_id);
    int32_t quick_sftp_list(const char* session_id, const char* path);
    int32_t quick_sftp_read_text(const char* session_id, const char* path);
    // 读取文件头部若干字节（max_bytes<=0 时取默认 512，内部上限 64 KiB），
    // 结果经 quick-sftp-head 事件返回（负载含 headHex），用于按魔数识别文件类型
    int32_t quick_sftp_read_head(const char* session_id, const char* path, int32_t max_bytes);
    int32_t quick_sftp_write_text(const char* session_id, const char* path, const char* content);
    // expected_mtime / expected_size < 0 表示不校验；expected_hash 为空串表示不校验；
    // force = 0 时远端被改动则返回 status=conflict
    int32_t quick_sftp_write_text_checked(const char* session_id, const char* path, const char* content,
                                          int64_t expected_mtime, int64_t expected_size,
                                          const char* expected_hash, int32_t force);
    int32_t quick_sftp_mkdir(const char* session_id, const char* path);
    int32_t quick_sftp_rm(const char* session_id, const char* path);
    int32_t quick_sftp_rename(const char* session_id, const char* from, const char* to);
    int32_t quick_sftp_download(const char* session_id, const char* remote_path, const char* local_path);
    int32_t quick_sftp_upload(const char* session_id, const char* local_path, const char* remote_path);
    int32_t quick_sftp_download_dir(const char* session_id, const char* remote_path, const char* local_path);
    int32_t quick_sftp_pause(const char* transfer_id);
    int32_t quick_sftp_resume(const char* transfer_id);
    int32_t quick_sftp_cancel(const char* transfer_id);
    int32_t quick_rec_start(const char* session_id, const char* file_path, int32_t mode);
    int32_t quick_rec_start_profile(const char* session_id, const char* request_json);
    int32_t quick_rec_stop(const char* session_id);
    // 录制状态（JSON RecordingStatus；未在录制返回 null）—— 实时大小要用它，
    // 因为待写数据在内核内存缓冲里，stat 文件读不到（见 ffi.rs 的说明）
    char* quick_rec_status(const char* session_id);

    // 隧道（端口转发）
    int32_t quick_tunnel_start(const char* tunnel_json);
    int32_t quick_tunnel_stop(const char* tunnel_id);

    // 系统监控 / 系统信息 / 进程采样（结果经 quick-monitor / quick-sysinfo / quick-proc 事件返回）
    int32_t quick_monitor_query(const char* session_id);
    int32_t quick_sysinfo_query(const char* session_id);
    int32_t quick_proc_query(const char* session_id);
    // 一次性命令执行（监控面板的进程操作；结果经 quick-exec 事件返回）
    int32_t quick_exec_command(const char* session_id, const char* command);
    // 进程因果链（从目标 PID 向上溯源到 init；结果经 quick-causality 事件返回）
    int32_t quick_causality_query(const char* session_id, uint32_t pid);

    // 加速卡 / 容器采集（结果经 quick-gpu / quick-npu / quick-docker /
    // quick-docker-res / quick-docker-inspect / quick-docker-compose 事件返回）
    int32_t quick_gpu_query(const char* session_id);
    int32_t quick_npu_query(const char* session_id);
    int32_t quick_docker_query(const char* session_id, int32_t with_size);
    int32_t quick_accel_query(const char* session_id, int32_t with_size, int32_t sections);
    int32_t quick_docker_resources_query(const char* session_id);
    int32_t quick_docker_inspect_query(const char* session_id, const char* container_id);
    int32_t quick_docker_compose_services_query(const char* session_id, const char* project,
                                                const char* config_files);
    // 容器日志流式跟随（长连接；分片经 quick-docker-logs、结束时经 quick-docker-logs-end 返回）
    int32_t quick_docker_logs_follow_start(const char* session_id, const char* container_id,
                                            int32_t tail, int32_t timestamps);
    int32_t quick_docker_logs_follow_stop(const char* session_id);
}

// ── 事件上行：TSFN ─────────────────────────────────────────────────────────
static napi_threadsafe_function g_tsfn = nullptr;

// Rust 线程 → 投递到 TSFN（线程安全，任何线程可调）
static void OnQcEvent(const QcEventData* ev, void* user_data) {
    auto* tsfn = static_cast<napi_threadsafe_function>(user_data);
    if (tsfn) {
        napi_call_threadsafe_function(tsfn, const_cast<QcEventData*>(ev), napi_tsfn_blocking);
    }
}

// JS 线程：把事件负载转成 (sessionId, type, Uint8Array) 并调用 JS 回调
static void CallJsCallback(napi_env env, napi_value js_cb, void* /*context*/, void* data) {
    auto* ev = static_cast<QcEventData*>(data);
    if (!ev) {
        return;
    }

    napi_value js_sid;
    napi_create_double(env, static_cast<double>(ev->session_id), &js_sid);

    napi_value js_type;
    napi_create_int32(env, ev->event_type, &js_type);

    napi_value js_data;
    void* buf = nullptr;
    napi_value ab;
    napi_create_arraybuffer(env, ev->data_len, &buf, &ab);
    if (ev->data && ev->data_len > 0) {
        std::memcpy(buf, ev->data, ev->data_len);
    }
    napi_create_typedarray(env, napi_uint8_array, ev->data_len, ab, 0, &js_data);

    napi_value args[3] = {js_sid, js_type, js_data};
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    napi_call_function(env, undefined, js_cb, 3, args, nullptr);

    qcore_free_event(ev);
}

// ArkTS: setEventCallback(cb) — 注册事件回调，内部创建 TSFN 并交给 Rust
static napi_value SetEventCallback(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1) {
        napi_throw_type_error(env, nullptr, "setEventCallback requires a callback");
        return nullptr;
    }

    napi_value resource_name;
    napi_create_string_utf8(env, "quickcore-events", NAPI_AUTO_LENGTH, &resource_name);
    napi_status status = napi_create_threadsafe_function(
        env, args[0], nullptr, resource_name, 0, 1, nullptr, nullptr, nullptr,
        CallJsCallback, &g_tsfn);
    if (status != napi_ok) {
        napi_throw_error(env, nullptr, "napi_create_threadsafe_function failed");
        return nullptr;
    }
    qcore_set_event_callback(OnQcEvent, g_tsfn);
    return nullptr;
}

// ── quickterm 事件上行：TSFN（(event, payload) 字符串对）──────────────────────
typedef struct QuickEventData {
    char* event;
    size_t event_len;
    char* payload;
    size_t payload_len;
} QuickEventData;

static napi_threadsafe_function g_quick_tsfn = nullptr;

static void OnQuickEvent(const uint8_t* event, int32_t event_len,
                       const uint8_t* payload, int32_t payload_len) {
    if (!g_quick_tsfn) {
        return;
    }
    auto* data = new QuickEventData;
    data->event = new char[event_len + 1];
    std::memcpy(data->event, event, event_len);
    data->event[event_len] = '\0';
    data->event_len = static_cast<size_t>(event_len);
    data->payload = new char[payload_len + 1];
    std::memcpy(data->payload, payload, payload_len);
    data->payload[payload_len] = '\0';
    data->payload_len = static_cast<size_t>(payload_len);
    napi_call_threadsafe_function(g_quick_tsfn, data, napi_tsfn_blocking);
}

static void CallQuickJs(napi_env env, napi_value js_cb, void* /*context*/, void* data) {
    auto* ev = static_cast<QuickEventData*>(data);
    if (!ev) {
        return;
    }
    napi_value js_event;
    napi_create_string_utf8(env, ev->event, ev->event_len, &js_event);
    napi_value js_payload;
    napi_create_string_utf8(env, ev->payload, ev->payload_len, &js_payload);
    napi_value args[2] = {js_event, js_payload};
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    napi_call_function(env, undefined, js_cb, 2, args, nullptr);
    delete[] ev->event;
    delete[] ev->payload;
    delete ev;
}

// ArkTS: quickSetEventCallback(cb: (event: string, payload: string) => void)
static napi_value QuickSetEventCallback(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) {
        napi_throw_type_error(env, nullptr, "quickSetEventCallback requires a callback");
        return nullptr;
    }
    napi_value resource_name;
    napi_create_string_utf8(env, "quickterm-events", NAPI_AUTO_LENGTH, &resource_name);
    napi_status status = napi_create_threadsafe_function(
        env, args[0], nullptr, resource_name, 0, 1, nullptr, nullptr, nullptr,
        CallQuickJs, &g_quick_tsfn);
    if (status != napi_ok) {
        napi_throw_error(env, nullptr, "napi_create_threadsafe_function failed");
        return nullptr;
    }
    quick_set_event_callback(OnQuickEvent);
    return nullptr;
}

// ArkTS: quickInit(configDir, logDir): number
static napi_value QuickInit(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t len1 = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len1);
    std::string config_dir(len1, '\0');
    napi_get_value_string_utf8(env, args[0], &config_dir[0], len1 + 1, &len1);
    size_t len2 = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &len2);
    std::string log_dir(len2, '\0');
    napi_get_value_string_utf8(env, args[1], &log_dir[0], len2 + 1, &len2);
    int32_t rc = quick_init(config_dir.c_str(), log_dir.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickCreateSession(configJson): number
static napi_value QuickCreateSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::string json(len, '\0');
    napi_get_value_string_utf8(env, args[0], &json[0], len + 1, &len);
    int32_t rc = quick_create_session(json.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickCreateTelnetSession(configJson): number
static napi_value QuickCreateTelnetSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::string json(len, '\0');
    napi_get_value_string_utf8(env, args[0], &json[0], len + 1, &len);
    int32_t rc = quick_create_telnet_session(json.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickCreateSerialSession(configJson): number
static napi_value QuickCreateSerialSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::string json(len, '\0');
    napi_get_value_string_utf8(env, args[0], &json[0], len + 1, &len);
    int32_t rc = quick_create_serial_session(json.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// 读一个字符串参数。缺失或不是字符串时返回空串 —— 调用方（quickImportScan）
// 对空串有明确含义（空目录、空来源、无主密码）。
static std::string ArgString(napi_env env, napi_value value) {
    if (!value) {
        return std::string();
    }
    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_string) {
        return std::string();
    }
    size_t len = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &len);
    std::string out(len, '\0');
    napi_get_value_string_utf8(env, value, &out[0], len + 1, &len);
    return out;
}

// ArkTS: quickListSerialPorts(): string — 返回 JSON 数组字符串（如 ["/dev/ttyS0","/dev/ttyUSB0"]）
static napi_value QuickListSerialPorts(napi_env env, napi_callback_info info) {
    char* out = quick_list_serial_ports();
    if (!out) {
        napi_value nullv;
        napi_get_null(env, &nullv);
        return nullv;
    }
    napi_value result;
    napi_create_string_utf8(env, out, NAPI_AUTO_LENGTH, &result);
    quick_free_string(out);
    return result;
}

// ArkTS: quickImportScan(dir, kind, masterPassword): string
// 解析第三方终端工具的会话导出（临时目录里的文件），返回
// {"sessions":[…],"warnings":[…],"skipped":n,"error":"…"}。
// 只解析不落库：合并进 SessionStore 由 ArkTS 负责。失败也返回 JSON（error 字段），
// 不返回 null —— 前台要能显示「WindTerm 主密码不正确」这种具体原因。
static napi_value QuickImportScan(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    std::string dir(ArgString(env, args[0]));
    std::string kind(ArgString(env, args[1]));
    std::string password(ArgString(env, args[2]));

    char* out = quick_import_scan(dir.c_str(), kind.c_str(), password.c_str());
    if (!out) {
        napi_value nullv;
        napi_get_null(env, &nullv);
        return nullv;
    }
    napi_value result;
    napi_create_string_utf8(env, out, NAPI_AUTO_LENGTH, &result);
    quick_free_string(out);
    return result;
}

// ArkTS: quickSerialFeed(sessionId, data: Uint8Array): number
// 把 USB 串口 / 蓝牙 SPP 收到的字节喂进外部传输串口会话（0 成功，-1 会话不存在）
static napi_value QuickSerialFeed(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t slen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &slen);
    std::string sid(slen, '\0');
    napi_get_value_string_utf8(env, args[0], &sid[0], slen + 1, &slen);
    bool is_typed = false;
    napi_is_typedarray(env, args[1], &is_typed);
    if (!is_typed) {
        napi_value result;
        napi_create_int32(env, -3, &result);
        return result;
    }
    napi_typedarray_type ttype;
    size_t len = 0;
    void* data = nullptr;
    napi_value ab;
    napi_get_typedarray_info(env, args[1], &ttype, &len, &data, &ab, nullptr);
    int32_t rc = quick_serial_feed(sid.c_str(), static_cast<const uint8_t*>(data),
                                   static_cast<int32_t>(len));
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickWrite(sessionId, data: Uint8Array): number
static napi_value QuickWrite(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t slen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &slen);
    std::string sid(slen, '\0');
    napi_get_value_string_utf8(env, args[0], &sid[0], slen + 1, &slen);
    bool is_typed = false;
    napi_is_typedarray(env, args[1], &is_typed);
    if (!is_typed) {
        napi_value result;
        napi_create_int32(env, -3, &result);
        return result;
    }
    napi_typedarray_type ttype;
    size_t len = 0;
    void* data = nullptr;
    napi_value ab;
    napi_get_typedarray_info(env, args[1], &ttype, &len, &data, &ab, nullptr);
    int32_t rc = quick_write(sid.c_str(), static_cast<const uint8_t*>(data), static_cast<int32_t>(len));
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickResize(sessionId, cols, rows): number
static napi_value QuickResize(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t slen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &slen);
    std::string sid(slen, '\0');
    napi_get_value_string_utf8(env, args[0], &sid[0], slen + 1, &slen);
    int32_t cols = 80;
    napi_get_value_int32(env, args[1], &cols);
    int32_t rows = 24;
    napi_get_value_int32(env, args[2], &rows);
    int32_t rc = quick_resize(sid.c_str(), cols, rows);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickAckOutput(sessionId, bytes): number
static napi_value QuickAckOutput(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t slen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &slen);
    std::string sid(slen, '\0');
    napi_get_value_string_utf8(env, args[0], &sid[0], slen + 1, &slen);
    int32_t bytes = 0;
    napi_get_value_int32(env, args[1], &bytes);
    int32_t rc = quick_ack_output(sid.c_str(), bytes);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickDisconnect(sessionId): number
static napi_value QuickDisconnect(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t slen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &slen);
    std::string sid(slen, '\0');
    napi_get_value_string_utf8(env, args[0], &sid[0], slen + 1, &slen);
    int32_t rc = quick_disconnect(sid.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ── quickterm 认证应答 / SFTP ────────────────────────────────────────────────

static std::string QuickGetStr(napi_env env, napi_value v) {
    size_t len = 0;
    napi_get_value_string_utf8(env, v, nullptr, 0, &len);
    std::string s(len, '\0');
    napi_get_value_string_utf8(env, v, &s[0], len + 1, &len);
    return s;
}

static napi_value QuickMakeInt(napi_env env, int32_t rc) {
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: quickKnownHostsExport(): string — known_hosts 全文（失败回空串，调用方不必判 null）
static napi_value QuickKnownHostsExport(napi_env env, napi_callback_info info) {
    char* out = quick_known_hosts_export();
    napi_value result;
    if (!out) {
        napi_create_string_utf8(env, "", 0, &result);
        return result;
    }
    napi_create_string_utf8(env, out, NAPI_AUTO_LENGTH, &result);
    quick_free_string(out);
    return result;
}

// ArkTS: quickKnownHostsReplace(content): number — 用文本整体覆盖（0 = 成功）
static napi_value QuickKnownHostsReplace(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string content = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_known_hosts_replace(content.c_str()));
}

// ── ZMODEM（终端内 rz / sz 文件传输）────────────────────────────────────────

// ArkTS: quickZmodemAcceptDownload(sessionId, saveDir): number
static napi_value QuickZmodemAcceptDownload(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string dir = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_zmodem_accept_download(sid.c_str(), dir.c_str()));
}

// ArkTS: quickZmodemAcceptUpload(sessionId, filesJson, conflictMode, preserveTimestamps): number
static napi_value QuickZmodemAcceptUpload(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string files = QuickGetStr(env, args[1]);
    std::string mode = QuickGetStr(env, args[2]);
    int32_t preserve = 1;
    napi_get_value_int32(env, args[3], &preserve);
    return QuickMakeInt(env,
        quick_zmodem_accept_upload(sid.c_str(), files.c_str(), mode.c_str(), preserve));
}

// ArkTS: quickZmodemCancel(sessionId): number
static napi_value QuickZmodemCancel(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_zmodem_cancel(sid.c_str()));
}

// ArkTS: quickRespondHostKey(requestId, accepted): number
static napi_value QuickRespondHostKey(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string id = QuickGetStr(env, args[0]);
    int32_t accepted = 0;
    napi_get_value_int32(env, args[1], &accepted);
    return QuickMakeInt(env, quick_respond_host_key(id.c_str(), accepted));
}

// ArkTS: quickRespondSshAuth(requestId, responseJson): number
static napi_value QuickRespondSshAuth(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string id = QuickGetStr(env, args[0]);
    std::string resp = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_respond_ssh_auth(id.c_str(), resp.c_str()));
}

// ArkTS: quickRespondOtp(requestId, responsesJson): number
static napi_value QuickRespondOtp(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string id = QuickGetStr(env, args[0]);
    std::string resp = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_respond_otp(id.c_str(), resp.c_str()));
}

// ArkTS: quickSftpHome(sessionId): number
static napi_value QuickSftpHome(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_sftp_home(sid.c_str()));
}

// ArkTS: quickSftpList(sessionId, path): number
static napi_value QuickSftpList(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string path = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_sftp_list(sid.c_str(), path.c_str()));
}

// ArkTS: quickSftpReadText(sessionId, path): number
static napi_value QuickSftpReadText(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string path = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_sftp_read_text(sid.c_str(), path.c_str()));
}

// ArkTS: quickSftpReadHead(sessionId, path, maxBytes?): number
// 只取文件头部字节（大文件同样允许），结果经 quick-sftp-head 事件返回
static napi_value QuickSftpReadHead(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string path = QuickGetStr(env, args[1]);
    int32_t max_bytes = 0;
    if (argc > 2 && args[2] != nullptr) {
        napi_get_value_int32(env, args[2], &max_bytes);
    }
    return QuickMakeInt(env, quick_sftp_read_head(sid.c_str(), path.c_str(), max_bytes));
}

// ArkTS: quickSftpWriteText(sessionId, path, content): number
static napi_value QuickSftpWriteText(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string path = QuickGetStr(env, args[1]);
    std::string content = QuickGetStr(env, args[2]);
    return QuickMakeInt(env, quick_sftp_write_text(sid.c_str(), path.c_str(), content.c_str()));
}

// ArkTS: quickSftpWriteTextChecked(sessionId, path, content, expectedMtime, expectedSize, expectedHash, force): number
// expectedMtime / expectedSize 传 -1 表示不校验，expectedHash 传空串表示不校验；
// force 传 0 时若远端文件已被改动，后端返回 status=conflict 而不覆盖文件。
static napi_value QuickSftpWriteTextChecked(napi_env env, napi_callback_info info) {
    size_t argc = 7;
    napi_value args[7] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string path = QuickGetStr(env, args[1]);
    std::string content = QuickGetStr(env, args[2]);
    int64_t expected_mtime = -1;
    int64_t expected_size = -1;
    if (argc > 3 && args[3] != nullptr) {
        napi_get_value_int64(env, args[3], &expected_mtime);
    }
    if (argc > 4 && args[4] != nullptr) {
        napi_get_value_int64(env, args[4], &expected_size);
    }
    std::string expected_hash = (argc > 5 && args[5] != nullptr) ? QuickGetStr(env, args[5]) : std::string();
    int32_t force = 1;
    if (argc > 6 && args[6] != nullptr) {
        napi_get_value_int32(env, args[6], &force);
    }
    return QuickMakeInt(env, quick_sftp_write_text_checked(sid.c_str(), path.c_str(), content.c_str(),
                                                           expected_mtime, expected_size,
                                                           expected_hash.c_str(), force));
}

// ArkTS: quickSftpMkdir(sessionId, path): number
static napi_value QuickSftpMkdir(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string path = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_sftp_mkdir(sid.c_str(), path.c_str()));
}

// ArkTS: quickSftpRm(sessionId, path): number
static napi_value QuickSftpRm(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string path = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_sftp_rm(sid.c_str(), path.c_str()));
}

// ArkTS: quickSftpRename(sessionId, from, to): number
static napi_value QuickSftpRename(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string from = QuickGetStr(env, args[1]);
    std::string to = QuickGetStr(env, args[2]);
    return QuickMakeInt(env, quick_sftp_rename(sid.c_str(), from.c_str(), to.c_str()));
}

// ArkTS: quickSftpDownload(sessionId, remotePath, localPath): number
// 整文件下载到本地沙箱路径，进度经 transfer-event，结果经 quick-sftp-done。
static napi_value QuickSftpDownload(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string remote = QuickGetStr(env, args[1]);
    std::string local = QuickGetStr(env, args[2]);
    return QuickMakeInt(env, quick_sftp_download(sid.c_str(), remote.c_str(), local.c_str()));
}

// ArkTS: quickSftpUpload(sessionId, localPath, remotePath): number
// 从本地沙箱路径读文件整文件上传，进度经 transfer-event，结果经 quick-sftp-done。
static napi_value QuickSftpUpload(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string local = QuickGetStr(env, args[1]);
    std::string remote = QuickGetStr(env, args[2]);
    return QuickMakeInt(env, quick_sftp_upload(sid.c_str(), local.c_str(), remote.c_str()));
}

// ArkTS: quickSftpDownloadDir(sessionId, remotePath, localPath): number
// 递归下载远端目录到本地沙箱路径，进度经 transfer-event，结果经 quick-sftp-done。
static napi_value QuickSftpDownloadDir(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string remote = QuickGetStr(env, args[1]);
    std::string local = QuickGetStr(env, args[2]);
    return QuickMakeInt(env, quick_sftp_download_dir(sid.c_str(), remote.c_str(), local.c_str()));
}

// ArkTS: quickSftpPause(transferId): number（transferId 取自 transfer-event 的 id）
static napi_value QuickSftpPause(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string tid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_sftp_pause(tid.c_str()));
}

// ArkTS: quickSftpResume(transferId): number
static napi_value QuickSftpResume(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string tid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_sftp_resume(tid.c_str()));
}

// ArkTS: quickSftpCancel(transferId): number
static napi_value QuickSftpCancel(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string tid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_sftp_cancel(tid.c_str()));
}

// ArkTS: quickRecStartProfile(sessionId, requestJson): number
// requestJson 字段（snake_case，均可省略）：base_path / path_template / mode /
// include_timestamps / include_io_labels / include_session_metadata /
// include_binary_transfer_payloads / rotation / existing_file_behavior / context。
// 最终文件路径由 Rust 依 base_path + path_template 生成，因此按天 / 按大小轮转才会生效。
static napi_value QuickRecStartProfile(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string request = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_rec_start_profile(sid.c_str(), request.c_str()));
}

// ArkTS: quickRecStop(sessionId): number
static napi_value QuickRecStop(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_rec_stop(sid.c_str()));
}

// ArkTS: quickRecStatus(sessionId): string — 录制状态 JSON（未在录制回空串）
// 前端每秒取一次算「已录多少」：written_bytes + queued_bytes
static napi_value QuickRecStatus(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    char* out = quick_rec_status(sid.c_str());
    napi_value result;
    if (!out) {
        napi_create_string_utf8(env, "", 0, &result);
        return result;
    }
    napi_create_string_utf8(env, out, NAPI_AUTO_LENGTH, &result);
    quick_free_string(out);
    return result;
}

// ArkTS: quickTunnelStart(tunnelJson): number
// tunnelJson 为 TunnelConfig 的 JSON 序列化（camelCase）。
static napi_value QuickTunnelStart(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string json = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_tunnel_start(json.c_str()));
}

// ArkTS: quickTunnelStop(tunnelId): number
static napi_value QuickTunnelStop(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string id = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_tunnel_stop(id.c_str()));
}

// ArkTS: quickMonitorQuery(sessionId): number —— 触发一轮远端监控采集
static napi_value QuickMonitorQuery(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_monitor_query(sid.c_str()));
}

// ArkTS: quickSysinfoQuery(sessionId): number —— 触发一次性系统信息采集
static napi_value QuickSysinfoQuery(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_sysinfo_query(sid.c_str()));
}

// ArkTS: quickProcQuery(sessionId): number —— 触发一轮进程列表采集
static napi_value QuickProcQuery(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, quick_proc_query(sid.c_str()));
}

// ArkTS: quickCausalityQuery(sessionId, pid): number —— 进程因果链溯源
// pid 已由前端从进程行解析成数字后传入，界面上没有自由输入能进到这里
static napi_value QuickCausalityQuery(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    int32_t pid = 0;
    napi_get_value_int32(env, args[1], &pid);
    return QuickMakeInt(env, quick_causality_query(sid.c_str(), pid > 0 ? static_cast<uint32_t>(pid) : 0));
}

// ArkTS: quickExecCommand(sessionId, command): number —— 在会话上执行一条一次性命令
// 退出码 / stdout / stderr 一并经 quick-exec 事件回传，供进程操作（kill/renice）反馈结果
static napi_value QuickExecCommand(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string cmd = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_exec_command(sid.c_str(), cmd.c_str()));
}

// 加速卡 / 容器采集：单会话参数（sessionId）
static napi_value QuickSessionQueryOneArg(
    napi_env env,
    napi_callback_info info,
    int32_t (*query)(const char*)) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    return QuickMakeInt(env, query(sid.c_str()));
}

// ArkTS: quickDockerQuery(sessionId, withSize): number —— 触发一轮容器列表采集
// withSize=false 走轻量采集（不带 --size，供监控栏轮询）；true 取完整数据（Docker 面板）
static napi_value QuickDockerQuery(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    bool with_size = false;
    napi_get_value_bool(env, args[1], &with_size);
    return QuickMakeInt(env, quick_docker_query(sid.c_str(), with_size ? 1 : 0));
}

// ArkTS: quickAccelQuery(sessionId, withSize, sections): number —— 触发一轮加速卡/容器合并采集
// 三者共用一条 SSH 通道：dropbear ≤2024.85 在通道开/关交替频繁时断言失败并 abort，
// 合并后由三次通道开关降为一次，可避免服务端进程崩溃导致断连
// sections 是分段位掩码（1=GPU 2=NPU 4=容器，见 types/libquick/Index.d.ts）：
// 只拼装、只回传被选中的分段，用户关掉的监控连脚本都不进；传 0 走全采（兼容旧调用）
static napi_value QuickAccelQuery(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    bool with_size = false;
    napi_get_value_bool(env, args[1], &with_size);
    int32_t sections = 0;
    if (argc >= 3 && args[2] != nullptr) {
        napi_get_value_int32(env, args[2], &sections);
    }
    return QuickMakeInt(env, quick_accel_query(sid.c_str(), with_size ? 1 : 0, sections));
}

// ArkTS: quickDockerResourcesQuery(sessionId): number —— 镜像/卷/网络/Compose 采集
static napi_value QuickDockerResourcesQuery(napi_env env, napi_callback_info info) {
    return QuickSessionQueryOneArg(env, info, quick_docker_resources_query);
}

// ArkTS: quickDockerInspectQuery(sessionId, containerId): number —— 单个容器详情
static napi_value QuickDockerInspectQuery(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string cid = QuickGetStr(env, args[1]);
    return QuickMakeInt(env, quick_docker_inspect_query(sid.c_str(), cid.c_str()));
}

// ArkTS: quickDockerComposeServicesQuery(sessionId, project, configFiles): number
// —— 展开 Compose 项目时按需拉取「服务 → 容器」两层，结果经 quick-docker-compose 事件返回。
// configFiles 取自 compose ls 回带的 ConfigFiles（逗号分隔的绝对路径），
// 服务清单必须由同一份配置推导，只传项目名会与配置文件里的服务对不上。
static napi_value QuickDockerComposeServicesQuery(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string project = QuickGetStr(env, args[1]);
    std::string files = QuickGetStr(env, args[2]);
    return QuickMakeInt(
        env, quick_docker_compose_services_query(sid.c_str(), project.c_str(), files.c_str()));
}

// ArkTS: quickDockerLogsFollowStart(sessionId, containerId, tail, timestamps): number
// —— 开始流式跟随容器日志（docker logs -f）。增量输出经 quick-docker-logs 事件分片上行，
// 流结束时补一条 quick-docker-logs-end。这是长连接接口，start 之后必须成对调用
// quickDockerLogsFollowStop，否则通道会一直挂在服务端。
// tail 为首次回补的行数（<=0 时按 200 兜底）；timestamps 对应 docker logs -t。
static napi_value QuickDockerLogsFollowStart(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string sid = QuickGetStr(env, args[0]);
    std::string cid = QuickGetStr(env, args[1]);
    int32_t tail = 200;
    if (argc >= 3 && args[2] != nullptr) {
        napi_get_value_int32(env, args[2], &tail);
    }
    bool timestamps = false;
    if (argc >= 4 && args[3] != nullptr) {
        napi_get_value_bool(env, args[3], &timestamps);
    }
    return QuickMakeInt(
        env,
        quick_docker_logs_follow_start(sid.c_str(), cid.c_str(), tail, timestamps ? 1 : 0));
}

// ArkTS: quickDockerLogsFollowStop(sessionId): number —— 停止流式跟随容器日志
// 返回 0 表示确实停掉了一条在跑的流，-1 表示本来就没在跟（调用方可据此忽略）。
static napi_value QuickDockerLogsFollowStop(napi_env env, napi_callback_info info) {
    return QuickSessionQueryOneArg(env, info, quick_docker_logs_follow_stop);
}

// ArkTS: mfaResponse(sessionId, response): number —— 应答 keyboard-interactive 的 MFA 提示
static napi_value MfaResponse(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

    char response[1024] = {0};
    size_t response_len = 0;
    if (argc > 1 && args[1] != nullptr) {
        napi_get_value_string_utf8(env, args[1], response, sizeof(response), &response_len);
    }

    int32_t rc = qcore_ssh_mfa_response((uint64_t)sid, response);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: mfaCancel(sessionId): number —— 取消 keyboard-interactive 的 MFA 提示
static napi_value MfaCancel(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

    int32_t rc = qcore_ssh_mfa_cancel((uint64_t)sid);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: probeHosts(list) — 主机在线探测（"host:port,..."，逐条 EVT_PROBE 回报）
static napi_value ProbeHosts(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::string list(len, '\0');
    napi_get_value_string_utf8(env, args[0], &list[0], len + 1, &len);

    qcore_ssh_probe_hosts(list.c_str());
    return nullptr;
}

// ── 凭据加密存储（AES-256-GCM）────────────────────────────────────────────

// ArkTS: credentialInit(keyDir): number — 初始化主密钥（传应用 filesDir）
static napi_value CredentialInit(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::string dir(len, '\0');
    napi_get_value_string_utf8(env, args[0], &dir[0], len + 1, &len);
    int32_t rc = credential_init(dir.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: credentialEncrypt(plaintext): string|null — 加密（返回 hex 密文）
static napi_value CredentialEncrypt(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::string pt(len, '\0');
    napi_get_value_string_utf8(env, args[0], &pt[0], len + 1, &len);
    char* out = credential_encrypt(pt.c_str());
    if (!out) {
        napi_value nullv;
        napi_get_null(env, &nullv);
        return nullv;
    }
    napi_value result;
    napi_create_string_utf8(env, out, NAPI_AUTO_LENGTH, &result);
    credential_free(out);
    return result;
}

// ArkTS: credentialDecrypt(ciphertext): string|null — 解密
static napi_value CredentialDecrypt(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::string ct(len, '\0');
    napi_get_value_string_utf8(env, args[0], &ct[0], len + 1, &len);
    char* out = credential_decrypt(ct.c_str());
    if (!out) {
        napi_value nullv;
        napi_get_null(env, &nullv);
        return nullv;
    }
    napi_value result;
    napi_create_string_utf8(env, out, NAPI_AUTO_LENGTH, &result);
    credential_free(out);
    return result;
}

// ── SSH 密钥管理（生成 / 解析）──────────────────────────────────────────────
// Rust 侧统一返回 JSON，ArkTS 直接 JSON.parse，这一层只做字符串搬运与空指针兜底。

// 取字符串参数；缺参或空串都归一成空串，与 Rust 侧"空串表示未提供"的约定对齐。
static std::string KeyArgToString(napi_env env, napi_value v) {
    if (v == nullptr) {
        return std::string();
    }
    size_t len = 0;
    if (napi_get_value_string_utf8(env, v, nullptr, 0, &len) != napi_ok || len == 0) {
        return std::string();
    }
    std::string s(len, '\0');
    napi_get_value_string_utf8(env, v, &s[0], len + 1, &len);
    return s;
}

// 把 Rust 返回的 char* 转成 napi string 并立即释放
static napi_value KeyResultToNapi(napi_env env, char* out) {
    if (!out) {
        napi_value nullv;
        napi_get_null(env, &nullv);
        return nullv;
    }
    napi_value result;
    napi_create_string_utf8(env, out, NAPI_AUTO_LENGTH, &result);
    qcore_ssh_key_free(out);
    return result;
}

// ArkTS: sshKeyGenerate(comment, passphrase): string — 生成 ed25519 密钥对（JSON）
static napi_value SshKeyGenerate(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string comment = KeyArgToString(env, argc > 0 ? args[0] : nullptr);
    std::string passphrase = KeyArgToString(env, argc > 1 ? args[1] : nullptr);
    char* out = qcore_ssh_key_generate(comment.c_str(), passphrase.c_str());
    return KeyResultToNapi(env, out);
}

// ArkTS: sshKeyInspect(privateKey, passphrase): string — 从私钥导出公钥与指纹（JSON）
static napi_value SshKeyInspect(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string pem = KeyArgToString(env, argc > 0 ? args[0] : nullptr);
    std::string passphrase = KeyArgToString(env, argc > 1 ? args[1] : nullptr);
    char* out = qcore_ssh_key_inspect(pem.c_str(), passphrase.c_str());
    return KeyResultToNapi(env, out);
}

// ── 原有探测函数 ───────────────────────────────────────────────────────────

static napi_value Version(napi_env env, napi_callback_info info)
{
    napi_value result;
    napi_create_string_utf8(env, qcore_version(), NAPI_AUTO_LENGTH, &result);
    return result;
}

static napi_value Add(napi_env env, napi_callback_info info)
{
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    double value0;
    napi_get_value_double(env, args[0], &value0);

    double value1;
    napi_get_value_double(env, args[1], &value1);

    napi_value sum;
    napi_create_double(env, qcore_add((int32_t)value0, (int32_t)value1), &sum);

    return sum;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        { "add", nullptr, Add, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "version", nullptr, Version, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "setEventCallback", nullptr, SetEventCallback, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "probeHosts", nullptr, ProbeHosts, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "credentialInit", nullptr, CredentialInit, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "credentialEncrypt", nullptr, CredentialEncrypt, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "credentialDecrypt", nullptr, CredentialDecrypt, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sshKeyGenerate", nullptr, SshKeyGenerate, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sshKeyInspect", nullptr, SshKeyInspect, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "mfaResponse", nullptr, MfaResponse, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "mfaCancel", nullptr, MfaCancel, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickInit", nullptr, QuickInit, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSetEventCallback", nullptr, QuickSetEventCallback, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickCreateSession", nullptr, QuickCreateSession, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickCreateTelnetSession", nullptr, QuickCreateTelnetSession, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickCreateSerialSession", nullptr, QuickCreateSerialSession, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickListSerialPorts", nullptr, QuickListSerialPorts, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickImportScan", nullptr, QuickImportScan, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "quickSerialFeed", nullptr, QuickSerialFeed, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickWrite", nullptr, QuickWrite, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickResize", nullptr, QuickResize, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickAckOutput", nullptr, QuickAckOutput, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickDisconnect", nullptr, QuickDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickRespondHostKey", nullptr, QuickRespondHostKey, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickRespondSshAuth", nullptr, QuickRespondSshAuth, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickRespondOtp", nullptr, QuickRespondOtp, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpHome", nullptr, QuickSftpHome, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpList", nullptr, QuickSftpList, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpReadText", nullptr, QuickSftpReadText, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpReadHead", nullptr, QuickSftpReadHead, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpWriteText", nullptr, QuickSftpWriteText, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpWriteTextChecked", nullptr, QuickSftpWriteTextChecked, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpMkdir", nullptr, QuickSftpMkdir, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpRm", nullptr, QuickSftpRm, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpRename", nullptr, QuickSftpRename, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpDownload", nullptr, QuickSftpDownload, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpUpload", nullptr, QuickSftpUpload, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpDownloadDir", nullptr, QuickSftpDownloadDir, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpPause", nullptr, QuickSftpPause, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpResume", nullptr, QuickSftpResume, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSftpCancel", nullptr, QuickSftpCancel, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickRecStartProfile", nullptr, QuickRecStartProfile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickRecStop", nullptr, QuickRecStop, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickRecStatus", nullptr, QuickRecStatus, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickTunnelStart", nullptr, QuickTunnelStart, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickTunnelStop", nullptr, QuickTunnelStop, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickMonitorQuery", nullptr, QuickMonitorQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickSysinfoQuery", nullptr, QuickSysinfoQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickProcQuery", nullptr, QuickProcQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickExecCommand", nullptr, QuickExecCommand, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickCausalityQuery", nullptr, QuickCausalityQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickDockerQuery", nullptr, QuickDockerQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickAccelQuery", nullptr, QuickAccelQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickDockerResourcesQuery", nullptr, QuickDockerResourcesQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickDockerInspectQuery", nullptr, QuickDockerInspectQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "quickDockerComposeServicesQuery", nullptr, QuickDockerComposeServicesQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickDockerLogsFollowStart", nullptr, QuickDockerLogsFollowStart, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickDockerLogsFollowStop", nullptr, QuickDockerLogsFollowStop, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickKnownHostsExport", nullptr, QuickKnownHostsExport, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickKnownHostsReplace", nullptr, QuickKnownHostsReplace, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickZmodemAcceptDownload", nullptr, QuickZmodemAcceptDownload, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickZmodemAcceptUpload", nullptr, QuickZmodemAcceptUpload, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "quickZmodemCancel", nullptr, QuickZmodemCancel, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);

    // RDP（FreeRDP 3.x）会话接口：rdpConnect / rdpDisconnect / rdpSendKey / ...
    // 与 Rust 侧 SSH/SFTP 接口共用同一个 exports 对象。
    RdpNapi::Init(env, exports);

    // VNC（原生 RFB 引擎）会话接口：vncConnect / vncProbeCertificate。
    // 注册到扩展系统后，后续通用 NAPI（渲染绑定 / 输入 / 剪贴板 / 光标）按 sessionId
    // 走 ProtocolAdapter 虚接口，无需为 VNC 单独开一套入口。
    registerVncAdapter();

    // XComponent + EGL/GLES 渲染器：registerNativeXComponent / setXComponentSurfaceId /
    // initRenderer / resizeRenderer / destroyRenderer / setRendererCanvasTransform 等。
    RendererNapi::Init(env, exports);

    // H.264/H.265 硬解：initDecoder / destroyDecoder / decodeActiveNative 等。
    DecoderNapi::Init(env, exports);
    return exports;
}
EXTERN_C_END

static napi_module demoModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "quick",
    .nm_priv = ((void*)0),
    .reserved = { 0 },
};

extern "C" __attribute__((constructor)) void RegisterQuickModule(void)
{
    napi_module_register(&demoModule);
}
