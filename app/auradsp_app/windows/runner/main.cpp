#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <iterator>
#include <string>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Single-instance mutex: prevent multiple app instances from conflicting on audio devices.
  // UI automation sets AURADSP_UI_TEST_INSTANCE so its isolated data directory
  // also gets an isolated mutex/window title; never activate a developer's
  // real AuraDSP window from a test process.
  wchar_t ui_test_instance[128] = {};
  const DWORD ui_test_len = ::GetEnvironmentVariableW(
      L"AURADSP_UI_TEST_INSTANCE", ui_test_instance,
      static_cast<DWORD>(std::size(ui_test_instance)));
  const bool is_ui_test_instance = ui_test_len > 0;
  const std::wstring window_title = is_ui_test_instance
      ? L"AuraDSP UI Test " + std::wstring(ui_test_instance)
      : L"AuraDSP";
  const std::wstring mutex_name = is_ui_test_instance
      ? L"Local\\AuraDSP_UI_Test_Mutex_" + std::wstring(ui_test_instance)
      : L"Local\\AuraDSP_SingleInstance_Mutex";
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, mutex_name.c_str());
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing_window = ::FindWindowW(
        L"FLUTTER_RUNNER_WIN32_WINDOW", window_title.c_str());
    if (!existing_window) {
      existing_window = ::FindWindowW(nullptr, window_title.c_str());
    }
    if (existing_window) {
      if (::IsIconic(existing_window)) {
        ::ShowWindow(existing_window, SW_RESTORE);
      } else {
        ::ShowWindow(existing_window, SW_SHOW);
      }
      ::SetForegroundWindow(existing_window);
    }
    if (single_instance_mutex) {
      ::CloseHandle(single_instance_mutex);
    }
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  // 默认尺寸是「外框」尺寸（含非客户区边框，本机实测约 15×38）。
  // 目标客户区 1360×862：左栏 216 + 左右页边距 32×2 + 内容上限 1080 = 1360，
  // 保证默认尺寸下 contentMaxW 能被真正取到，而不是被边框吃掉 15px。
  Win32Window::Size size(1376, 900);
  // 最小尺寸须在 Create 之前设置（Create 时按 DPI 缩放并交给 WM_GETMINMAXINFO）。
  // 外框 1176×800 → 客户区约 1161×762，低于此值左栏 + 内容区会把 8pt 留白压塌。
  window.SetMinimumSize(Win32Window::Size(1176, 800));
  if (!window.Create(window_title, origin, size)) {
    ::CoUninitialize();
    if (single_instance_mutex) {
      ::ReleaseMutex(single_instance_mutex);
      ::CloseHandle(single_instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance_mutex) {
    ::ReleaseMutex(single_instance_mutex);
    ::CloseHandle(single_instance_mutex);
  }
  return EXIT_SUCCESS;
}
