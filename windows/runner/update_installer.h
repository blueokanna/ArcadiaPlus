#ifndef RUNNER_UPDATE_INSTALLER_H_
#define RUNNER_UPDATE_INSTALLER_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
CreateUpdateInstallerChannel(flutter::BinaryMessenger* messenger, HWND window);

#endif  // RUNNER_UPDATE_INSTALLER_H_
