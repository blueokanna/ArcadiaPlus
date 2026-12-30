// NAPI wrapper around the Rust engine entry points.
//
// The VPN extension process is an ArkTS host; the engine inside it is the
// ArcadiaPlus Rust crate, statically linked into this shared library. Every
// function here is a thin, panic-safe bridge: argument coercion, one call into
// `rust/src/ohos_ffi.rs`, and an integer code back (see that file for the
// meaning of each code — the ArkTS side reports them verbatim).
//
// The one piece of real machinery is `setProtectCallback`: ArkTS passes a JS
// function, the Rust engine calls it from arbitrary threads for every socket
// it opens, and a thread-safe function carries those calls onto the JS thread.
// A worker may connect only after ArkTS has acknowledged the same socket.

#include "socket_protection.h"

#include <cmath>
#include <fcntl.h>
#include <memory>
#include <string>
#include <thread>
#include <unistd.h>

#include <napi/native_api.h>

extern "C" {
#ifdef ARCADIA_ENGINE_SHA256
__attribute__((visibility("default"), used))
extern const char arcadia_ohos_archive_id[] = "arcadia-rust-archive-sha256=" ARCADIA_ENGINE_SHA256;
#endif
int32_t arcadia_ohos_start(const char* config_path, const char* geoip_path,
                           const char* log_path, int32_t tun_fd,
                           int32_t protect_process, const char* mode);
int32_t arcadia_ohos_stop(void);
int32_t arcadia_ohos_running(void);
int32_t arcadia_network_changed(void);
int32_t arcadia_ohos_network_changed(const char* addresses);
int32_t arcadia_ohos_selector(const char* group, const char* member, void* context,
                              void (*receive)(void*, const uint8_t*, size_t));
int32_t arcadia_ohos_query(const char* command, const char* argument, void* context,
                           void (*receive)(void*, const uint8_t*, size_t));
int32_t arcadia_ohos_set_protect_callback(int32_t (*callback)(int32_t));
int32_t arcadia_ohos_set_proxy_mode(const char* mode);
}

static SocketProtection protection;
static napi_threadsafe_function dispatcher = nullptr;
static std::thread::id js_thread;

static void CloseDuplicate(int fd) { close(fd); }

static void CallProtectOnJsThread(napi_env env, napi_value callback, void*, void* data) {
    if (!env || !callback) return;
    const auto ticket = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(data));
    const int fd = protection.Begin(ticket, [](int original) {
        return fcntl(original, F_DUPFD_CLOEXEC, 0);
    });
    if (fd < 0) return;
    napi_value args[2], global;
    if (napi_create_int32(env, fd, &args[0]) != napi_ok ||
        napi_create_uint32(env, ticket, &args[1]) != napi_ok ||
        napi_get_global(env, &global) != napi_ok ||
        napi_call_function(env, global, callback, 2, args, nullptr) != napi_ok) {
        protection.Complete(ticket, false, CloseDuplicate);
    }
}

static int32_t ProtectCallbackFromEngine(int32_t fd) {
    if (std::this_thread::get_id() == js_thread) return 0;
    return protection.Protect(fd) ? 1 : 0;
}

static int32_t ClearProtection() {
    // Wake waiters before taking Corduit's callback write lock. SetDispatcher
    // also joins any in-progress enqueue before we release the NAPI handle.
    protection.SetDispatcher(nullptr);
    if (!dispatcher) return 0;
    const int32_t code = arcadia_ohos_set_protect_callback(nullptr);
    napi_release_threadsafe_function(dispatcher, napi_tsfn_abort);
    dispatcher = nullptr;
    return code;
}

static napi_value CompleteProtect(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2], result;
    uint32_t ticket;
    bool success;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 2 ||
        napi_get_value_uint32(env, args[0], &ticket) != napi_ok ||
        napi_get_value_bool(env, args[1], &success) != napi_ok) {
        napi_throw_type_error(env, nullptr, "completeProtect expects (ticket, success)");
        return nullptr;
    }
    protection.Complete(ticket, success, CloseDuplicate);
    napi_get_undefined(env, &result);
    return result;
}

/// Read a string argument into `out`; `false` when the value is not a string.
static bool ValueToString(napi_env env, napi_value value, std::string* out) {
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_string) {
        return false;
    }
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        return false;
    }
    std::string text(length, '\0');
    size_t written = 0;
    if (napi_get_value_string_utf8(env, value, text.data(), length + 1, &written) != napi_ok) {
        return false;
    }
    text.resize(written);
    if (text.find('\0') != std::string::npos) return false;
    *out = std::move(text);
    return true;
}

/// Read a number argument into `out`; `false` when the value is not a number.
static bool ValueToInt32(napi_env env, napi_value value, int32_t* out) {
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_number) {
        return false;
    }
    double number;
    if (napi_get_value_double(env, value, &number) != napi_ok || !std::isfinite(number) ||
        number < INT32_MIN || number > INT32_MAX || std::trunc(number) != number) return false;
    *out = static_cast<int32_t>(number);
    return true;
}

/// Read a boolean argument into `out`; `false` when the value is not a boolean.
static bool ValueToBool(napi_env env, napi_value value, bool* out) {
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_boolean) {
        return false;
    }
    return napi_get_value_bool(env, value, out) == napi_ok;
}

struct EngineWork {
    enum class Task { Start, Stop, Rules, Speed, NetworkChanged };
    explicit EngineWork(Task task) : task(task) {}
    const Task task;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string config, geoip, log, mode;
    std::string argument, reply;
    int32_t fd = -1;
    bool process = false;
    bool hasDnsSnapshot = false;
    int32_t code = -1;
};

// Startup can itself dial a socket. Never block the ArkTS loop that must
// complete its protection, or run the engine's shutdown wait on that loop.
static void RunEngine(napi_env, void* data) {
    auto& job = *static_cast<EngineWork*>(data);
    switch (job.task) {
        case EngineWork::Task::Start:
            job.code = arcadia_ohos_start(job.config.c_str(), job.geoip.c_str(), job.log.c_str(),
                                          job.fd, job.process ? 1 : 0, job.mode.c_str());
            break;
        case EngineWork::Task::Stop:
            job.code = arcadia_ohos_stop();
            break;
        case EngineWork::Task::NetworkChanged:
            job.code = job.hasDnsSnapshot ? arcadia_ohos_network_changed(job.argument.c_str())
                                          : arcadia_network_changed();
            break;
        case EngineWork::Task::Rules:
        case EngineWork::Task::Speed:
            job.code = arcadia_ohos_query(job.task == EngineWork::Task::Rules ? "rules" : "speed-run",
                job.argument.c_str(), &job.reply,
                [](void* context, const uint8_t* bytes, size_t length) {
                    static_cast<std::string*>(context)->assign(reinterpret_cast<const char*>(bytes), length);
                });
            break;
    }
}

static void EngineFinished(napi_env env, napi_status status, void* data) {
    std::unique_ptr<EngineWork> job(static_cast<EngineWork*>(data));
    napi_value result;
    if (job->task == EngineWork::Task::Rules || job->task == EngineWork::Task::Speed) {
        if (status != napi_ok || job->code != 0 ||
            napi_create_string_utf8(env, job->reply.data(), job->reply.size(), &result) != napi_ok) {
            napi_get_null(env, &result);
        }
    } else {
        napi_create_int32(env, status == napi_ok ? job->code : -1, &result);
    }
    napi_resolve_deferred(env, job->deferred, result);
    napi_delete_async_work(env, job->work);
}

static napi_value QueueEngine(napi_env env, std::unique_ptr<EngineWork> job) {
    napi_value name, promise;
    if (napi_create_string_utf8(env, "arcadia_engine", NAPI_AUTO_LENGTH, &name) != napi_ok ||
        napi_create_promise(env, &job->deferred, &promise) != napi_ok ||
        napi_create_async_work(env, nullptr, name, RunEngine, EngineFinished,
                               job.get(), &job->work) != napi_ok ||
        napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->work) napi_delete_async_work(env, job->work);
        napi_throw_error(env, nullptr, "Cannot schedule the VPN engine");
        return nullptr;
    }
    job.release();
    return promise;
}

static napi_value StartVpn(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value argv[6];
    auto job = std::make_unique<EngineWork>(EngineWork::Task::Start);
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc != 6 ||
        !ValueToString(env, argv[0], &job->config) ||
        !ValueToString(env, argv[1], &job->geoip) ||
        !ValueToString(env, argv[2], &job->log) ||
        !ValueToInt32(env, argv[3], &job->fd) ||
        !ValueToBool(env, argv[4], &job->process) ||
        !ValueToString(env, argv[5], &job->mode)) {
        napi_throw_type_error(env, nullptr, "Invalid VPN configuration, descriptor or routing mode");
        return nullptr;
    }
    if (job->fd < 0) {
        napi_throw_range_error(env, nullptr, "startVpn received a negative tun descriptor");
        return nullptr;
    }
    return QueueEngine(env, std::move(job));
}

static napi_value StopVpn(napi_env env, napi_callback_info) {
    protection.SetDispatcher(nullptr);
    return QueueEngine(env, std::make_unique<EngineWork>(EngineWork::Task::Stop));
}

static napi_value NetworkChanged(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value arg;
    auto job = std::make_unique<EngineWork>(EngineWork::Task::NetworkChanged);
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) != napi_ok ||
        (argc && (!ValueToString(env, arg, &job->argument) || job->argument.size() > 1024))) {
        napi_throw_type_error(env, nullptr, "Invalid DNS address list");
        return nullptr;
    }
    job->hasDnsSnapshot = argc != 0;
    return QueueEngine(env, std::move(job));
}

static napi_value QueueQuery(napi_env env, napi_callback_info info, EngineWork::Task task) {
    size_t argc = 1;
    napi_value arg;
    auto job = std::make_unique<EngineWork>(task);
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) != napi_ok || argc != 1 ||
        !ValueToString(env, arg, &job->argument)) {
        napi_throw_type_error(env, nullptr, "Expected an engine query");
        return nullptr;
    }
    return QueueEngine(env, std::move(job));
}

static napi_value Rules(napi_env env, napi_callback_info info) {
    return QueueQuery(env, info, EngineWork::Task::Rules);
}

static napi_value MeasureSpeed(napi_env env, napi_callback_info info) {
    return QueueQuery(env, info, EngineWork::Task::Speed);
}

static napi_value IsRunning(napi_env env, napi_callback_info) {
    napi_value result;
    napi_get_boolean(env, arcadia_ohos_running() == 1, &result);
    return result;
}

static napi_value ReadReply(napi_env env, decltype(&arcadia_ohos_query) invoke,
                            const char* name, const char* argument) {
    struct Reply { napi_env env; napi_value value; } reply{env, nullptr};
    const auto code = invoke(name, argument, &reply, [](void* context, const uint8_t* bytes, size_t length) {
        auto& out = *static_cast<Reply*>(context);
        napi_create_string_utf8(out.env, reinterpret_cast<const char*>(bytes), length, &out.value);
    });
    if (code != 0 || !reply.value) napi_get_null(env, &reply.value);
    return reply.value;
}

static napi_value Query(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2];
    std::string command, argument;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 2 ||
        !ValueToString(env, args[0], &command) || !ValueToString(env, args[1], &argument)) {
        napi_throw_type_error(env, nullptr, "Expected a tracker command and argument");
        return nullptr;
    }
    if (command == "speed-run") {
        napi_throw_type_error(env, nullptr, "Speed measurements require a worker");
        return nullptr;
    }
    return ReadReply(env, arcadia_ohos_query, command.c_str(), argument.c_str());
}

static napi_value Selector(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2];
    std::string group, member;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1 ||
        !ValueToString(env, args[0], &group) || group.empty() ||
        (argc == 2 && (!ValueToString(env, args[1], &member) || member.empty()))) {
        napi_throw_type_error(env, nullptr, "Expected a group and optional member name");
        return nullptr;
    }
    return ReadReply(env, arcadia_ohos_selector, group.c_str(), argc == 2 ? member.c_str() : nullptr);
}

static napi_value SetProxyMode(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1) {
        napi_throw_type_error(env, nullptr, "setProxyMode expects (mode)");
        return nullptr;
    }
    std::string mode;
    if (!ValueToString(env, argv[0], &mode)) {
        napi_throw_type_error(env, nullptr, "setProxyMode expects a string");
        return nullptr;
    }
    const int32_t code = arcadia_ohos_set_proxy_mode(mode.c_str());
    napi_value result = nullptr;
    napi_create_int32(env, code, &result);
    return result;
}

static napi_value SetProtectCallback(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    // Decide first, mutate second: an argument of the wrong type must not
    // tear down the callback that is currently in place. `setProtectCallback()`
    // with no argument (or with nothing/undefined) is the documented way to
    // clear it.
    napi_valuetype type = napi_undefined;
    const bool clearing =
        argc < 1 ||
        (napi_typeof(env, argv[0], &type) == napi_ok &&
         (type == napi_undefined || type == napi_null));
    if (!clearing && type != napi_function) {
        napi_throw_type_error(env, nullptr, "setProtectCallback expects a function");
        return nullptr;
    }

    const auto cleared = ClearProtection();
    if (clearing || cleared != 0) {
        napi_value result = nullptr;
        napi_create_int32(env, cleared, &result);
        return result;
    }

    napi_threadsafe_function created = nullptr;
    napi_value resource_name = nullptr;
    napi_create_string_utf8(env, "arcadia_protect", NAPI_AUTO_LENGTH, &resource_name);
    const napi_status status = napi_create_threadsafe_function(
        env, argv[0], nullptr, resource_name, SocketProtection::capacity, 1, nullptr, nullptr, nullptr,
        CallProtectOnJsThread, &created);
    if (status != napi_ok) {
        napi_throw_error(env, nullptr, "failed to create the protect thread-safe function");
        return nullptr;
    }
    dispatcher = created;
    js_thread = std::this_thread::get_id();
    protection.SetDispatcher([](uint32_t ticket) {
        return napi_call_threadsafe_function(dispatcher, reinterpret_cast<void*>(
            static_cast<uintptr_t>(ticket)), napi_tsfn_nonblocking) == napi_ok;
    });
    const int32_t code = arcadia_ohos_set_protect_callback(ProtectCallbackFromEngine);
    if (code != 0) ClearProtection();
    napi_value result = nullptr;
    napi_create_int32(env, code, &result);
    return result;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor descriptors[] = {
        {"startVpn", nullptr, StartVpn, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopVpn", nullptr, StopVpn, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"networkChanged", nullptr, NetworkChanged, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isRunning", nullptr, IsRunning, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"selector", nullptr, Selector, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"query", nullptr, Query, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rules", nullptr, Rules, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"measureSpeed", nullptr, MeasureSpeed, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setProxyMode", nullptr, SetProxyMode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setProtectCallback", nullptr, SetProtectCallback, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"completeProtect", nullptr, CompleteProtect, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    if (napi_add_env_cleanup_hook(env, [](void*) { ClearProtection(); }, nullptr) != napi_ok) {
        napi_throw_error(env, nullptr, "Cannot register VPN cleanup");
        return nullptr;
    }
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}
EXTERN_C_END

static napi_module arcadia_core_module = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "arcadia_core",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterArcadiaCoreModule(void) {
    napi_module_register(&arcadia_core_module);
}
