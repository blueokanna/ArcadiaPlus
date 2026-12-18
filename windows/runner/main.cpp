#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
#ifdef ARCADIA_MEMORY_BENCHMARK
  constexpr wchar_t instance_name[] = L"Local\\ArcadiaPlus.MemoryBenchmark";
#else
  constexpr wchar_t instance_name[] = L"Local\\ArcadiaPlus.Desktop";
#endif
  const HANDLE app_instance = ::CreateMutexW(nullptr, FALSE, instance_name);
  const DWORD instance_error = ::GetLastError();
  if (!app_instance || instance_error == ERROR_ALREADY_EXISTS) {
    if (app_instance) ::CloseHandle(app_instance);
    if (auto window = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"ArcadiaPlus")) {
      ::ShowWindow(window, SW_RESTORE);
      ::SetForegroundWindow(window);
    }
    return instance_error == ERROR_ALREADY_EXISTS ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_gpu_preference(flutter::GpuPreference::HighPerformancePreference);

  std::vector<std::string> command_line_arguments = GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"ArcadiaPlus", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
