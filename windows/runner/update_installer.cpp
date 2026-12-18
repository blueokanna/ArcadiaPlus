#include "update_installer.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <filesystem>
#include <optional>
#include <string>

namespace {

using Value = flutter::EncodableValue;
namespace fs = std::filesystem;

constexpr wchar_t kUninstallKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\"
    L"{E4BD9BC7-9DC9-469E-9F38-BA84DB86AC22}_is1";

enum class InstallScope { kUser, kMachine };

std::optional<InstallScope> GetInstallScope() {
  std::wstring executable(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (length == 0 || length >= executable.size()) return std::nullopt;
  executable.resize(length);

  for (const HKEY hive : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
    std::wstring directory(32768, L'\0');
    DWORD bytes = static_cast<DWORD>(directory.size() * sizeof(wchar_t));
    if (::RegGetValueW(hive, kUninstallKey, L"InstallLocation",
                       RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY, nullptr,
                       directory.data(), &bytes) != ERROR_SUCCESS) {
      continue;
    }
    directory.resize(wcslen(directory.c_str()));
    const fs::path install_directory(directory);
    std::error_code error;
    if (install_directory.is_absolute() &&
        fs::equivalent(install_directory / L"arcadiaplus.exe", executable,
                       error)) {
      return hive == HKEY_CURRENT_USER ? InstallScope::kUser
                                     : InstallScope::kMachine;
    }
  }
  return std::nullopt;
}

bool LaunchInstaller(HWND window, const std::string& path) {
  const auto scope = GetInstallScope();
  const fs::path installer = fs::u8path(path);
  if (!scope || !installer.is_absolute() || installer.extension() != L".exe") {
    return false;
  }

  const std::wstring directory = installer.parent_path().wstring();
  SHELLEXECUTEINFOW request = {};
  request.cbSize = sizeof(request);
  request.fMask =
      SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI | SEE_MASK_NOCLOSEPROCESS;
  request.hwnd = window;
  request.lpVerb = *scope == InstallScope::kMachine ? L"runas" : L"open";
  request.lpFile = installer.c_str();
  request.lpDirectory = directory.c_str();
  request.lpParameters = *scope == InstallScope::kMachine ? L"/ALLUSERS"
                                                          : L"/CURRENTUSER";
  request.nShow = SW_SHOWNORMAL;
  if (!::ShellExecuteExW(&request) || !request.hProcess) return false;
  ::CloseHandle(request.hProcess);
  return true;
}

}  // namespace

std::unique_ptr<flutter::MethodChannel<Value>> CreateUpdateInstallerChannel(
    flutter::BinaryMessenger* messenger, HWND window) {
  auto channel = std::make_unique<flutter::MethodChannel<Value>>(
      messenger, "com.arcadiaplus/update", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([window](const auto& call, auto result) {
    if (call.method_name() == "isInstallerManaged") {
      result->Success(Value(GetInstallScope().has_value()));
    } else if (call.method_name() == "launchInstaller") {
      const auto* arguments = call.arguments();
      const auto* path = arguments ? std::get_if<std::string>(arguments) : nullptr;
      if (!path || !LaunchInstaller(window, *path)) {
        result->Success(Value(false));
        return;
      }
      result->Success(Value(true));
      // The normal close message lets Flutter restore the proxy before exit.
      ::PostMessageW(window, WM_CLOSE, 0, 0);
    } else {
      result->NotImplemented();
    }
  });
  return channel;
}
