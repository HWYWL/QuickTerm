#include "napi/native_api.h"
#include <algorithm>
#include <cstring>
#include <string>
#include <vector>

// ── meatcore (Rust) C ABI 声明 ─────────────────────────────────────────────
// 与 rust/src/*.rs 中的 #[no_mangle] 函数对应。
typedef struct MeatEventData {
    uint64_t session_id;
    int32_t event_type;
    uint8_t* data;
    size_t data_len;
} MeatEventData;

typedef void (*MeatEventCallback)(const MeatEventData* ev, void* user_data);

extern "C" {
    const char* meat_version();
    int32_t meat_add(int32_t a, int32_t b);
    int32_t meat_str_len(const char* input);

    int32_t meat_ssh_connect(uint64_t session_id, const char* host, uint16_t port,
                             const char* user, const char* password,
                             const char* key_path, const char* key_passphrase);
    int32_t meat_ssh_write(uint64_t session_id, const uint8_t* data, size_t len);
    int32_t meat_ssh_resize(uint64_t session_id, uint32_t cols, uint32_t rows);
    int32_t meat_ssh_view(uint64_t session_id, uint32_t offset);
    int32_t meat_ssh_disconnect(uint64_t session_id);
    int32_t meat_ssh_active_count();
    int32_t meat_ssh_monitor_query(uint64_t session_id);
    int32_t meat_ssh_sysinfo_query(uint64_t session_id);
    int32_t meat_ssh_proc_query(uint64_t session_id);
    int32_t meat_ssh_probe_hosts(const char* list);

    // SFTP
    int32_t meat_sftp_list(uint64_t session_id, const char* path);
    int32_t meat_sftp_mkdir(uint64_t session_id, const char* path);
    int32_t meat_sftp_rm(uint64_t session_id, const char* path, int32_t is_dir);
    int32_t meat_sftp_rename(uint64_t session_id, const char* from, const char* to);
    int32_t meat_sftp_read_text(uint64_t session_id, const char* path);
    int32_t meat_sftp_download(uint64_t session_id, const char* path);
    int32_t meat_sftp_download_cancel(uint64_t session_id);
    int32_t meat_sftp_write_text(uint64_t session_id, const char* path,
                                 const uint8_t* data, size_t len);
    int32_t meat_sftp_upload_begin(uint64_t session_id, const char* path);
    int32_t meat_sftp_upload_chunk(uint64_t session_id, const uint8_t* data, size_t len);
    int32_t meat_sftp_upload_end(uint64_t session_id);
    int32_t meat_sftp_upload_cancel(uint64_t session_id);
    int32_t meat_ssh_term_search(uint64_t session_id, const char* keyword);
    int32_t meat_sftp_close(uint64_t session_id);

    // 隧道（端口转发）
    int32_t meat_ssh_tunnel_start(uint64_t session_id, const char* rules);
    int32_t meat_ssh_tunnel_stop(uint64_t session_id);

    void meat_set_event_callback(MeatEventCallback cb, void* user_data);
    void meat_free_event(MeatEventData* ev);
}

// ── 事件上行：TSFN ─────────────────────────────────────────────────────────
static napi_threadsafe_function g_tsfn = nullptr;

// Rust 线程 → 投递到 TSFN（线程安全，任何线程可调）
static void OnMeatEvent(const MeatEventData* ev, void* user_data) {
    auto* tsfn = static_cast<napi_threadsafe_function>(user_data);
    if (tsfn) {
        napi_call_threadsafe_function(tsfn, const_cast<MeatEventData*>(ev), napi_tsfn_blocking);
    }
}

// JS 线程：把事件负载转成 (sessionId, type, Uint8Array) 并调用 JS 回调
static void CallJsCallback(napi_env env, napi_value js_cb, void* /*context*/, void* data) {
    auto* ev = static_cast<MeatEventData*>(data);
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

    meat_free_event(ev);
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
    napi_create_string_utf8(env, "meatcore-events", NAPI_AUTO_LENGTH, &resource_name);
    napi_status status = napi_create_threadsafe_function(
        env, args[0], nullptr, resource_name, 0, 1, nullptr, nullptr, nullptr,
        CallJsCallback, &g_tsfn);
    if (status != napi_ok) {
        napi_throw_error(env, nullptr, "napi_create_threadsafe_function failed");
        return nullptr;
    }
    meat_set_event_callback(OnMeatEvent, g_tsfn);
    return nullptr;
}

// ── SSH 会话接口 ───────────────────────────────────────────────────────────

// ArkTS: createSession(sessionId, host, port, user, password, keyPath, keyPassphrase): number
// keyPath 非空走私钥认证（口令可空），否则密码认证
static napi_value CreateSession(napi_env env, napi_callback_info info) {
    size_t argc = 7;
    napi_value args[7] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

    char host[512] = {0};
    size_t host_len = 0;
    napi_get_value_string_utf8(env, args[1], host, sizeof(host), &host_len);

    int32_t port = 22;
    napi_get_value_int32(env, args[2], &port);

    char user[256] = {0};
    size_t user_len = 0;
    napi_get_value_string_utf8(env, args[3], user, sizeof(user), &user_len);

    char password[512] = {0};
    size_t pass_len = 0;
    napi_get_value_string_utf8(env, args[4], password, sizeof(password), &pass_len);

    char key_path[1024] = {0};
    size_t key_len = 0;
    napi_get_value_string_utf8(env, args[5], key_path, sizeof(key_path), &key_len);

    char key_pass[512] = {0};
    size_t key_pass_len = 0;
    napi_get_value_string_utf8(env, args[6], key_pass, sizeof(key_pass), &key_pass_len);

    int32_t rc = meat_ssh_connect((uint64_t)sid, host, (uint16_t)port, user, password,
                                  key_path, key_pass);

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: writeInput(sessionId, data: Uint8Array): number
static napi_value WriteInput(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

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

    int32_t rc = meat_ssh_write((uint64_t)sid, static_cast<const uint8_t*>(data), len);

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: resizeTerminal(sessionId, cols, rows): number
static napi_value ResizeTerminal(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    int32_t cols = 80;
    napi_get_value_int32(env, args[1], &cols);
    int32_t rows = 24;
    napi_get_value_int32(env, args[2], &rows);

    int32_t rc = meat_ssh_resize((uint64_t)sid, (uint32_t)cols, (uint32_t)rows);

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: viewTerminal(sessionId, offset): number — 滚轮回看视口（0=实时屏）
static napi_value ViewTerminal(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    int32_t offset = 0;
    napi_get_value_int32(env, args[1], &offset);

    int32_t rc = meat_ssh_view((uint64_t)sid, (uint32_t)std::max(0, offset));

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: disconnect(sessionId): number
static napi_value Disconnect(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

    int32_t rc = meat_ssh_disconnect((uint64_t)sid);

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: monitorStart(sessionId): number
// ArkTS: monitorQuery(sessionId): number
static napi_value MonitorQuery(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

    int32_t rc = meat_ssh_monitor_query((uint64_t)sid);

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sysinfoQuery(sessionId): number
static napi_value SysinfoQuery(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

    int32_t rc = meat_ssh_sysinfo_query((uint64_t)sid);

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: procQuery(sessionId): number
static napi_value ProcQuery(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

    int32_t rc = meat_ssh_proc_query((uint64_t)sid);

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

    meat_ssh_probe_hosts(list.c_str());
    return nullptr;
}

// ── SFTP ────────────────────────────────────────────────────────────────────

// ArkTS: sftpList(sessionId, path): number
static napi_value SftpList(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string path(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &path[0], plen + 1, &plen);
    int32_t rc = meat_sftp_list((uint64_t)sid, path.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpMkdir(sessionId, path): number
static napi_value SftpMkdir(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string path(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &path[0], plen + 1, &plen);
    int32_t rc = meat_sftp_mkdir((uint64_t)sid, path.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpRm(sessionId, path, isDir): number
static napi_value SftpRm(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string path(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &path[0], plen + 1, &plen);
    int32_t is_dir = 0;
    napi_get_value_int32(env, args[2], &is_dir);
    int32_t rc = meat_sftp_rm((uint64_t)sid, path.c_str(), is_dir);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpRename(sessionId, from, to): number
static napi_value SftpRename(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t flen = 0, tlen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &flen);
    std::string from(flen, '\0');
    napi_get_value_string_utf8(env, args[1], &from[0], flen + 1, &flen);
    napi_get_value_string_utf8(env, args[2], nullptr, 0, &tlen);
    std::string to(tlen, '\0');
    napi_get_value_string_utf8(env, args[2], &to[0], tlen + 1, &tlen);
    int32_t rc = meat_sftp_rename((uint64_t)sid, from.c_str(), to.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpReadText(sessionId, path): number
static napi_value SftpReadText(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string path(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &path[0], plen + 1, &plen);
    int32_t rc = meat_sftp_read_text((uint64_t)sid, path.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpDownload(sessionId, path): number — 下载文件（EVT_SFTP_FILE 回原始字节）
static napi_value SftpDownload(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string path(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &path[0], plen + 1, &plen);
    int32_t rc = meat_sftp_download((uint64_t)sid, path.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpWriteText(sessionId, path, content: string): number
static napi_value SftpWriteText(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string path(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &path[0], plen + 1, &plen);
    size_t clen = 0;
    napi_get_value_string_utf8(env, args[2], nullptr, 0, &clen);
    std::string content(clen, '\0');
    napi_get_value_string_utf8(env, args[2], &content[0], clen + 1, &clen);
    int32_t rc = meat_sftp_write_text((uint64_t)sid, path.c_str(),
                                      (const uint8_t*)content.data(), content.size());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpUploadBegin(sessionId, remotePath): number — 开始上传（打开远端 CREATE|WRITE|TRUNCATE）
static napi_value SftpUploadBegin(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string path(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &path[0], plen + 1, &plen);
    int32_t rc = meat_sftp_upload_begin((uint64_t)sid, path.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpUploadChunk(sessionId, data: Uint8Array): number — 追加一块数据
static napi_value SftpUploadChunk(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);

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

    int32_t rc = meat_sftp_upload_chunk((uint64_t)sid, static_cast<const uint8_t*>(data), len);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpUploadEnd(sessionId): number — 结束上传（flush + close → EVT_SFTP_DONE）
static napi_value SftpUploadEnd(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    int32_t rc = meat_sftp_upload_end((uint64_t)sid);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpUploadCancel(sessionId): number — 取消上传（删除远端半成品 → EVT_ERROR）
static napi_value SftpUploadCancel(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    int32_t rc = meat_sftp_upload_cancel((uint64_t)sid);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpDownloadCancel(sessionId): number — 取消下载（置位取消标志 → EVT_ERROR）
static napi_value SftpDownloadCancel(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    int32_t rc = meat_sftp_download_cancel((uint64_t)sid);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: termSearch(sessionId, keyword): number — 终端搜索（EVT_TERM_TEXT 回命中 + EVT_SCREEN 定位）
static napi_value TermSearch(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t plen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &plen);
    std::string keyword(plen, '\0');
    napi_get_value_string_utf8(env, args[1], &keyword[0], plen + 1, &plen);
    int32_t rc = meat_ssh_term_search((uint64_t)sid, keyword.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: sftpClose(sessionId): number
static napi_value SftpClose(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    int32_t rc = meat_sftp_close((uint64_t)sid);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ── 隧道（端口转发）────────────────────────────────────────────────────────

// ArkTS: tunnelStart(sessionId, rules): number — 启动/重建隧道（每行一条规则）
static napi_value TunnelStart(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    size_t rlen = 0;
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &rlen);
    std::string rules(rlen, '\0');
    napi_get_value_string_utf8(env, args[1], &rules[0], rlen + 1, &rlen);
    int32_t rc = meat_ssh_tunnel_start((uint64_t)sid, rules.c_str());
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ArkTS: tunnelStop(sessionId): number
static napi_value TunnelStop(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    int32_t rc = meat_ssh_tunnel_stop((uint64_t)sid);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

// ── 原有探测函数 ───────────────────────────────────────────────────────────

static napi_value Version(napi_env env, napi_callback_info info)
{
    napi_value result;
    napi_create_string_utf8(env, meat_version(), NAPI_AUTO_LENGTH, &result);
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
    napi_create_double(env, meat_add((int32_t)value0, (int32_t)value1), &sum);

    return sum;
}

static napi_value StrLen(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    std::vector<char> buf(len + 1);
    napi_get_value_string_utf8(env, args[0], buf.data(), len + 1, &len);

    napi_value result;
    napi_create_int32(env, meat_str_len(buf.data()), &result);
    return result;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        { "add", nullptr, Add, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "version", nullptr, Version, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "strLen", nullptr, StrLen, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "setEventCallback", nullptr, SetEventCallback, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "createSession", nullptr, CreateSession, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "writeInput", nullptr, WriteInput, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "resizeTerminal", nullptr, ResizeTerminal, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "viewTerminal", nullptr, ViewTerminal, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "termSearch", nullptr, TermSearch, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "disconnect", nullptr, Disconnect, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "monitorQuery", nullptr, MonitorQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sysinfoQuery", nullptr, SysinfoQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "procQuery", nullptr, ProcQuery, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "probeHosts", nullptr, ProbeHosts, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpList", nullptr, SftpList, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpMkdir", nullptr, SftpMkdir, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpRm", nullptr, SftpRm, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpRename", nullptr, SftpRename, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpReadText", nullptr, SftpReadText, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpDownload", nullptr, SftpDownload, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpDownloadCancel", nullptr, SftpDownloadCancel, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpWriteText", nullptr, SftpWriteText, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpUploadBegin", nullptr, SftpUploadBegin, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpUploadChunk", nullptr, SftpUploadChunk, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpUploadEnd", nullptr, SftpUploadEnd, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpUploadCancel", nullptr, SftpUploadCancel, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpClose", nullptr, SftpClose, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "tunnelStart", nullptr, TunnelStart, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "tunnelStop", nullptr, TunnelStop, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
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
