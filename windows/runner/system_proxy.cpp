#include "system_proxy.h"

#include <windows.h>
#include <wininet.h>
#include <shlobj.h>
#include <shellapi.h>
#include <propsys.h>
#include <wrl/client.h>
#include <flutter/standard_method_codec.h>
#include <array>
#include <filesystem>
#include <map>
#include <set>
#include <string>

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;

bool ReadElevation(bool& elevated, DWORD& error) {
  HANDLE token;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    error = ::GetLastError();
    return false;
  }
  TOKEN_ELEVATION state{};
  DWORD size = 0;
  const BOOL ok = ::GetTokenInformation(token, TokenElevation, &state,
                                       sizeof(state), &size);
  if (!ok) error = ::GetLastError();
  ::CloseHandle(token);
  elevated = state.TokenIsElevated != 0;
  return ok != FALSE;
}

bool RelaunchElevated(HWND window, DWORD& error) {
  std::wstring executable(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (length == 0 || length >= executable.size()) {
    error = ::GetLastError();
    return false;
  }
  executable.resize(length);
  const auto directory = std::filesystem::path(executable).parent_path();
  SHELLEXECUTEINFOW request{};
  request.cbSize = sizeof(request);
  request.fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI | SEE_MASK_NOCLOSEPROCESS;
  request.hwnd = window;
  request.lpVerb = L"runas";
  request.lpFile = executable.c_str();
  request.lpDirectory = directory.c_str();
  request.lpParameters = L"--wait-for-previous-instance";
  request.nShow = SW_SHOWNORMAL;
  if (!::ShellExecuteExW(&request)) {
    error = ::GetLastError();
    return false;
  }
  if (!request.hProcess) {
    error = ERROR_INVALID_HANDLE;
    return false;
  }
  ::CloseHandle(request.hProcess);
  return true;
}

std::string Utf8(const wchar_t* text) {
  if (!text || !*text) return {};
  const int length = static_cast<int>(wcslen(text));
  const int size = WideCharToMultiByte(CP_UTF8, 0, text, length, nullptr, 0,
                                     nullptr, nullptr);
  std::string result(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, length, result.data(), size, nullptr,
                      nullptr);
  return result;
}

HRESULT ReadAppNames(Map& names) {
  using Microsoft::WRL::ComPtr;
  ComPtr<IShellItem> folder;
  HRESULT hr = SHGetKnownFolderItem(FOLDERID_AppsFolder, KF_FLAG_DEFAULT,
                                   nullptr, IID_PPV_ARGS(&folder));
  if (FAILED(hr)) return hr;
  ComPtr<IEnumShellItems> items;
  hr = folder->BindToHandler(nullptr, BHID_EnumItems, IID_PPV_ARGS(&items));
  if (FAILED(hr)) return hr;
  PROPERTYKEY app_id{};
  hr = PSGetPropertyKeyFromName(L"System.AppUserModel.ID", &app_id);
  if (FAILED(hr)) return hr;

  std::map<std::string, std::set<std::string>> by_family;
  for (;;) {
    ComPtr<IShellItem> item;
    hr = items->Next(1, item.GetAddressOf(), nullptr);
    if (hr != S_OK) break;
    ComPtr<IShellItem2> app;
    if (FAILED(item.As(&app))) continue;
    PWSTR id = nullptr;
    const HRESULT id_result = app->GetString(app_id, &id);
    std::string application_id = SUCCEEDED(id_result) ? Utf8(id) : "";
    CoTaskMemFree(id);
    const auto separator = application_id.find('!');
    if (separator == std::string::npos || separator == 0) continue;

    PWSTR label = nullptr;
    const HRESULT label_result = app->GetDisplayName(SIGDN_NORMALDISPLAY, &label);
    std::string display_name = SUCCEEDED(label_result) ? Utf8(label) : "";
    CoTaskMemFree(label);
    if (!display_name.empty()) {
      by_family[application_id.substr(0, separator)].insert(std::move(display_name));
    }
  }
  if (FAILED(hr)) return hr;
  for (const auto& [family, labels] : by_family) {
    flutter::EncodableList values;
    for (const auto& label : labels) values.emplace_back(label);
    names.emplace(Value(family), Value(std::move(values)));
  }
  return S_OK;
}

bool Wide(const Map& map, const char* key, std::wstring& result) {
  const auto item = map.find(Value(key));
  if (item == map.end()) return false;
  const auto text = std::get_if<std::string>(&item->second);
  if (!text || text->find('\0') != std::string::npos) return false;
  if (text->empty()) { result.clear(); return true; }
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
      text->data(), static_cast<int>(text->size()), nullptr, 0);
  if (!size) return false;
  result.resize(size);
  return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->data(),
      static_cast<int>(text->size()), result.data(), size) == size;
}

bool ReadOptions(Map& state, DWORD& error, DWORD flags_option) {
  std::array<INTERNET_PER_CONN_OPTIONW, 4> options{};
  options[0].dwOption = flags_option;
  options[1].dwOption = INTERNET_PER_CONN_PROXY_SERVER;
  options[2].dwOption = INTERNET_PER_CONN_PROXY_BYPASS;
  options[3].dwOption = INTERNET_PER_CONN_AUTOCONFIG_URL;
  INTERNET_PER_CONN_OPTION_LISTW list{};
  list.dwSize = sizeof(list);
  list.dwOptionCount = static_cast<DWORD>(options.size());
  list.pOptions = options.data(); // NULL connection selects LAN settings.
  DWORD size = sizeof(list);
  const BOOL ok = InternetQueryOptionW(nullptr,
      INTERNET_OPTION_PER_CONNECTION_OPTION, &list, &size);
  error = ok ? ERROR_SUCCESS : GetLastError();
  if (ok) {
    state[Value("flags")] = Value(static_cast<int64_t>(options[0].Value.dwValue));
    state[Value("server")] = Value(Utf8(options[1].Value.pszValue));
    state[Value("bypass")] = Value(Utf8(options[2].Value.pszValue));
    state[Value("autoConfigUrl")] = Value(Utf8(options[3].Value.pszValue));
  }
  for (size_t i = 1; i < options.size(); ++i) {
    if (options[i].Value.pszValue) GlobalFree(options[i].Value.pszValue);
  }
  return ok != FALSE;
}

bool Read(Map& state, DWORD& error) {
  // FLAGS reports effective autodetection, which can hide the saved WPAD bit.
  // FLAGS_UI preserves the user's settings for verification and restoration.
  if (ReadOptions(state, error, INTERNET_PER_CONN_FLAGS_UI)) return true;
  if (error != ERROR_INVALID_PARAMETER && error != ERROR_INTERNET_INVALID_OPTION)
    return false;
  return ReadOptions(state, error, INTERNET_PER_CONN_FLAGS);
}

bool Apply(const Map& state, DWORD& error) {
  const auto item = state.find(Value("flags"));
  if (item == state.end()) { error = ERROR_INVALID_PARAMETER; return false; }
  int64_t flags = -1;
  if (const auto value = std::get_if<int32_t>(&item->second)) flags = *value;
  if (const auto value = std::get_if<int64_t>(&item->second)) flags = *value;
  std::wstring server, bypass, auto_url;
  if (flags < 0 || flags > 15 || !Wide(state, "server", server) ||
      !Wide(state, "bypass", bypass) || !Wide(state, "autoConfigUrl", auto_url) ||
      ((flags & PROXY_TYPE_PROXY) && server.empty())) {
    error = ERROR_INVALID_PARAMETER;
    return false;
  }
  std::array<INTERNET_PER_CONN_OPTIONW, 4> options{};
  options[0].dwOption = INTERNET_PER_CONN_FLAGS;
  options[0].Value.dwValue = static_cast<DWORD>(flags);
  options[1].dwOption = INTERNET_PER_CONN_PROXY_SERVER;
  options[1].Value.pszValue = server.data();
  options[2].dwOption = INTERNET_PER_CONN_PROXY_BYPASS;
  options[2].Value.pszValue = bypass.data();
  options[3].dwOption = INTERNET_PER_CONN_AUTOCONFIG_URL;
  options[3].Value.pszValue = auto_url.data();
  INTERNET_PER_CONN_OPTION_LISTW list{};
  list.dwSize = sizeof(list);
  list.dwOptionCount = static_cast<DWORD>(options.size());
  list.pOptions = options.data();
  if (!InternetSetOptionW(nullptr, INTERNET_OPTION_PER_CONNECTION_OPTION,
                         &list, sizeof(list))) {
    error = GetLastError();
    return false;
  }
  // Notify both WinINET clients and the cached proxy resolver.
  if (!InternetSetOptionW(nullptr, INTERNET_OPTION_SETTINGS_CHANGED, nullptr, 0) ||
      !InternetSetOptionW(nullptr, INTERNET_OPTION_REFRESH, nullptr, 0)) {
    error = GetLastError();
    return false;
  }
  return true;
}
} // namespace

std::unique_ptr<flutter::MethodChannel<Value>> CreateSystemProxyChannel(
    flutter::BinaryMessenger* messenger, HWND window) {
  auto channel = std::make_unique<flutter::MethodChannel<Value>>(
      messenger, "com.arcadiaplus/windows_proxy",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([window](const auto& call, auto result) {
    DWORD error = ERROR_SUCCESS;
    Map state;
    if (call.method_name() == "read") {
      if (Read(state, error)) { result->Success(Value(state)); return; }
    } else if (call.method_name() == "isElevated") {
      bool elevated = false;
      if (ReadElevation(elevated, error)) {
        result->Success(Value(elevated));
      } else {
        result->Error("token_elevation", "Could not read the current Windows token",
                      Value(static_cast<int64_t>(error)));
      }
      return;
    } else if (call.method_name() == "relaunchElevated") {
      if (RelaunchElevated(window, error)) {
        result->Success(Value(true));
        ::PostMessageW(window, WM_CLOSE, 0, 0);
      } else if (error == ERROR_CANCELLED) {
        result->Success(Value(false));
      } else {
        result->Error("relaunch_elevated", "Windows could not start ArcadiaPlus as administrator",
                      Value(static_cast<int64_t>(error)));
      }
      return;
    } else if (call.method_name() == "appNames") {
      const HRESULT hr = ReadAppNames(state);
      if (SUCCEEDED(hr)) {
        result->Success(Value(std::move(state)));
      } else {
        result->Error("apps_folder", "Windows app names could not be read",
                      Value(static_cast<int64_t>(hr)));
      }
      return;
    } else if (call.method_name() == "apply") {
      const auto args = call.arguments();
      const auto map = args ? std::get_if<Map>(args) : nullptr;
      if (!map) { result->Error("invalid_arguments", "Proxy state is required"); return; }
      Map previous;
      if (Read(previous, error)) {
        if (Apply(*map, error)) { result->Success(); return; }
        DWORD restore_error = ERROR_SUCCESS;
        if (!Apply(previous, restore_error)) {
          Map errors;
          errors[Value("apply")] = Value(static_cast<int64_t>(error));
          errors[Value("restore")] = Value(static_cast<int64_t>(restore_error));
          result->Error("wininet_restore", "Windows proxy update and rollback failed",
                        Value(errors));
          return;
        }
      }
    } else { result->NotImplemented(); return; }
    result->Error("wininet", "Windows proxy operation failed",
                  Value(static_cast<int64_t>(error)));
  });
  return channel;
}
