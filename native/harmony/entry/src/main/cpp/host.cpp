#include <ace/xcomponent/native_interface_xcomponent.h>
#include <napi/native_api.h>
#include <native_window/external_window.h>

#include <cmath>
#include <cstdint>
#include <fcntl.h>
#include <mutex>
#include <string>
#include <utility>

extern "C" {
struct ArcadiaAppHandle;
struct ArcadiaWorker;
ArcadiaAppHandle* arcadia_app_open(const char*, uint64_t, void (*)(uint64_t));
void arcadia_app_close(ArcadiaAppHandle*);
int32_t arcadia_app_poll(ArcadiaAppHandle*);
char* arcadia_app_semantics(const ArcadiaAppHandle*);
void arcadia_string_free(char*);
int32_t arcadia_app_action(ArcadiaAppHandle*, const char*);
char* arcadia_app_take_clipboard(ArcadiaAppHandle*);
bool arcadia_app_back(ArcadiaAppHandle*);
int32_t arcadia_app_input(ArcadiaAppHandle*, int32_t, float, float);
void arcadia_app_environment(ArcadiaAppHandle*, bool, bool, const char*);
void arcadia_app_import(ArcadiaAppHandle*, int32_t, const char*);
void arcadia_app_import_subscription(ArcadiaAppHandle*, const char*);
void arcadia_app_import_clipboard(ArcadiaAppHandle*, const char*);
void arcadia_app_scan_qr(ArcadiaAppHandle*, const char*);
ArcadiaWorker* arcadia_harmony_open(void*, const ArcadiaAppHandle*, uint64_t, void (*)(uint64_t, uint32_t));
void arcadia_harmony_close(ArcadiaWorker*);
void arcadia_harmony_update(ArcadiaWorker*, uint32_t, uint32_t, float, float, bool);
}

namespace {
std::mutex surfaceLock;
std::mutex callbackLock;
ArcadiaAppHandle* app = nullptr;
ArcadiaWorker* worker = nullptr;
void* window = nullptr;
uint32_t width = 0;
uint32_t height = 0;
float scale = 1;
float refresh = 60;
bool visible = false;
uint64_t generation = 0;
napi_threadsafe_function callback = nullptr;

void notify(uint64_t key, uint32_t event) {
    std::lock_guard lock(callbackLock);
    if (key == generation && callback != nullptr) {
        napi_call_threadsafe_function(callback, reinterpret_cast<void*>(static_cast<uintptr_t>(event)), napi_tsfn_nonblocking);
    }
}

void engineWake(uint64_t key) { notify(key, 0); }
void canvasError(uint64_t key) { notify(key, 1); }

void dispatch(napi_env env, napi_value handler, void*, void* data) {
    if (env == nullptr || handler == nullptr) return;
    napi_value value = nullptr;
    napi_value global = nullptr;
    if (napi_create_uint32(env, static_cast<uint32_t>(reinterpret_cast<uintptr_t>(data)), &value) == napi_ok &&
        napi_get_global(env, &global) == napi_ok) {
        napi_call_function(env, global, handler, 1, &value, nullptr);
    }
}

void updateSurface() {
    if (window != nullptr && worker == nullptr && app != nullptr && visible && width > 0 && height > 0) {
        worker = arcadia_harmony_open(window, app, generation, notify);
        if (worker == nullptr) canvasError(generation);
    }
    if (worker != nullptr) arcadia_harmony_update(worker, width, height, scale, refresh, visible);
}

void measure(OH_NativeXComponent* component, void* handle) {
    uint64_t w = 0;
    uint64_t h = 0;
    if (OH_NativeXComponent_GetXComponentSize(component, handle, &w, &h) == OH_NATIVEXCOMPONENT_RESULT_SUCCESS &&
        w <= UINT32_MAX && h <= UINT32_MAX) {
        width = static_cast<uint32_t>(w);
        height = static_cast<uint32_t>(h);
    }
}

void releaseSurface() {
    arcadia_harmony_close(std::exchange(worker, nullptr));
    if (window != nullptr) OH_NativeWindow_NativeObjectUnreference(std::exchange(window, nullptr));
    width = height = 0;
}

void created(OH_NativeXComponent* component, void* handle) {
    std::lock_guard lock(surfaceLock);
    if (handle == nullptr || window == handle) return;
    if (OH_NativeWindow_NativeObjectReference(handle) != 0) { canvasError(generation); return; }
    releaseSurface();
    window = handle;
    measure(component, handle);
    updateSurface();
}

void changed(OH_NativeXComponent* component, void* handle) {
    std::lock_guard lock(surfaceLock);
    if (window != handle) return;
    measure(component, handle);
    updateSurface();
}

void destroyed(OH_NativeXComponent*, void* handle) {
    std::lock_guard lock(surfaceLock);
    if (window == handle && handle != nullptr) releaseSurface();
}

bool readString(napi_env env, napi_value value, std::string& text, size_t limit = 4096) {
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || length > limit) return false;
    text.resize(length + 1);
    if (napi_get_value_string_utf8(env, value, text.data(), text.size(), &length) != napi_ok) return false;
    text.resize(length);
    return text.find('\0') == std::string::npos;
}

napi_value boolean(napi_env env, bool value) {
    napi_value result = nullptr;
    napi_get_boolean(env, value, &result);
    return result;
}

void closeApplication() {
    visible = false;
    arcadia_harmony_close(std::exchange(worker, nullptr));
    arcadia_app_close(std::exchange(app, nullptr));
    std::lock_guard lock(callbackLock);
    if (auto old = std::exchange(callback, nullptr); old != nullptr) napi_release_threadsafe_function(old, napi_tsfn_abort);
}

napi_value openApplication(napi_env env, napi_callback_info info) {
    size_t count = 2;
    napi_value args[2]{};
    std::string path;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 2 ||
        !readString(env, args[0], path) || path.empty()) return boolean(env, false);
    napi_value name = nullptr;
    napi_threadsafe_function next = nullptr;
    if (napi_create_string_utf8(env, "ArcadiaPro UI", NAPI_AUTO_LENGTH, &name) != napi_ok ||
        napi_create_threadsafe_function(env, args[1], nullptr, name, 8, 1, nullptr, nullptr, nullptr, dispatch, &next) != napi_ok) {
        return boolean(env, false);
    }
    napi_unref_threadsafe_function(env, next);
    std::lock_guard lock(surfaceLock);
    closeApplication();
    {
        std::lock_guard callbackGuard(callbackLock);
        callback = next;
        ++generation;
    }
    app = arcadia_app_open(path.c_str(), generation, engineWake);
    return boolean(env, app != nullptr);
}

napi_value environment(napi_env env, napi_callback_info info) {
    size_t count = 5;
    napi_value args[5]{};
    std::string locale;
    double density = 1;
    double rate = 60;
    bool dark = false;
    bool reduced = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 5 ||
        !readString(env, args[0], locale) || napi_get_value_bool(env, args[1], &dark) != napi_ok ||
        napi_get_value_bool(env, args[2], &reduced) != napi_ok || napi_get_value_double(env, args[3], &density) != napi_ok ||
        napi_get_value_double(env, args[4], &rate) != napi_ok || !std::isfinite(density) || !std::isfinite(rate)) return nullptr;
    std::lock_guard lock(surfaceLock);
    scale = static_cast<float>(density);
    refresh = static_cast<float>(rate);
    if (app != nullptr) arcadia_app_environment(app, dark, reduced, locale.c_str());
    updateSurface();
    return nullptr;
}

napi_value poll(napi_env env, napi_callback_info) {
    std::lock_guard lock(surfaceLock);
    const int32_t delay = arcadia_app_poll(app);
    updateSurface();
    napi_value result = nullptr;
    napi_create_int32(env, delay, &result);
    return result;
}

napi_value semantics(napi_env env, napi_callback_info) {
    std::lock_guard lock(surfaceLock);
    auto message = arcadia_app_semantics(app);
    napi_value result = nullptr;
    if (message != nullptr) {
        napi_create_string_utf8(env, message, NAPI_AUTO_LENGTH, &result);
        arcadia_string_free(message);
    }
    return result;
}

napi_value takeClipboard(napi_env env, napi_callback_info) {
    std::lock_guard lock(surfaceLock);
    auto text = arcadia_app_take_clipboard(app);
    napi_value result = nullptr;
    if (text != nullptr) {
        napi_create_string_utf8(env, text, NAPI_AUTO_LENGTH, &result);
        arcadia_string_free(text);
    }
    return result;
}

napi_value integer(napi_env env, int32_t value) {
    napi_value result = nullptr;
    napi_create_int32(env, value, &result);
    return result;
}

napi_value action(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg = nullptr;
    std::string token;
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) != napi_ok || count != 1 ||
        !readString(env, arg, token, 32 * 1024 * 1024)) return integer(env, 0);
    std::lock_guard lock(surfaceLock);
    return integer(env, arcadia_app_action(app, token.c_str()));
}

napi_value back(napi_env env, napi_callback_info) {
    std::lock_guard lock(surfaceLock);
    return boolean(env, arcadia_app_back(app));
}

napi_value input(napi_env env, napi_callback_info info) {
    size_t count = 3;
    napi_value args[3]{};
    int32_t kind = 0;
    double x = 0;
    double y = 0;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 3 ||
        napi_get_value_int32(env, args[0], &kind) != napi_ok ||
        napi_get_value_double(env, args[1], &x) != napi_ok ||
        napi_get_value_double(env, args[2], &y) != napi_ok || !std::isfinite(x) || !std::isfinite(y)) {
        return integer(env, 0);
    }
    std::lock_guard lock(surfaceLock);
    const auto action = arcadia_app_input(app, kind, static_cast<float>(x), static_cast<float>(y));
    updateSurface();
    return integer(env, action);
}

napi_value setVisible(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg = nullptr;
    bool shown = false;
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) == napi_ok && count == 1 &&
        napi_get_value_bool(env, arg, &shown) == napi_ok) {
        std::lock_guard lock(surfaceLock);
        visible = shown;
        updateSurface();
    }
    return nullptr;
}

napi_value detach(napi_env, napi_callback_info) {
    std::lock_guard lock(surfaceLock);
    closeApplication();
    return nullptr;
}

napi_value importProfile(napi_env env, napi_callback_info info) {
    size_t count = 2;
    napi_value args[2]{};
    int32_t fd = -1;
    std::string name;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 2 &&
        napi_get_value_int32(env, args[0], &fd) == napi_ok && readString(env, args[1], name)) {
        std::lock_guard lock(surfaceLock);
        if (app != nullptr) arcadia_app_import(app, fcntl(fd, F_DUPFD_CLOEXEC, 0), name.c_str());
    }
    return nullptr;
}

napi_value importSubscription(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg = nullptr;
    std::string url;
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) != napi_ok || count != 1 ||
        !readString(env, arg, url, 32 * 1024)) return nullptr;
    std::lock_guard lock(surfaceLock);
    arcadia_app_import_subscription(app, url.c_str());
    return nullptr;
}

napi_value importClipboard(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg = nullptr;
    std::string text;
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) != napi_ok || count != 1) return nullptr;
    const bool valid = readString(env, arg, text, 16 * 1024 * 1024);
    std::lock_guard lock(surfaceLock);
    arcadia_app_import_clipboard(app, valid ? text.c_str() : nullptr);
    return nullptr;
}

napi_value scanQr(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg = nullptr;
    std::string text;
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) != napi_ok) return nullptr;
    const bool valid = count == 1 && readString(env, arg, text, 8192);
    std::lock_guard lock(surfaceLock);
    arcadia_app_scan_qr(app, valid ? text.c_str() : nullptr);
    return nullptr;
}

void cleanup(void*) {
    std::lock_guard surfaceGuard(surfaceLock);
    closeApplication();
    releaseSurface();
}

napi_value init(napi_env env, napi_value exports) {
    napi_value object = nullptr;
    OH_NativeXComponent* component = nullptr;
    if (napi_get_named_property(env, exports, OH_NATIVE_XCOMPONENT_OBJ, &object) == napi_ok &&
        napi_unwrap(env, object, reinterpret_cast<void**>(&component)) == napi_ok && component != nullptr) {
        static OH_NativeXComponent_Callback listeners{created, changed, destroyed, nullptr};
        OH_NativeXComponent_RegisterCallback(component, &listeners);
    } else {
        napi_add_env_cleanup_hook(env, cleanup, nullptr);
    }
    const napi_property_descriptor api[] = {
        {"open", nullptr, openApplication, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"environment", nullptr, environment, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"poll", nullptr, poll, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"semantics", nullptr, semantics, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"action", nullptr, action, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeClipboard", nullptr, takeClipboard, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"back", nullptr, back, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"input", nullptr, input, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setVisible", nullptr, setVisible, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"detach", nullptr, detach, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"importProfile", nullptr, importProfile, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"importSubscription", nullptr, importSubscription, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"importClipboard", nullptr, importClipboard, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"scanQr", nullptr, scanQr, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(api) / sizeof(api[0]), api);
    return exports;
}

napi_module module{1, 0, nullptr, init, "arcadia_host", nullptr, {nullptr}};
}  // namespace

extern "C" __attribute__((constructor)) void RegisterArcadiaHost() { napi_module_register(&module); }
