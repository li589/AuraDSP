#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <iterator>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// APP-34（2026-12-21）：UI 测试实例标记会拼进互斥名（`Local\...`）与窗口
// 标题，只接受安全字符集：反斜杠会改写对象命名空间路径，控制字符等一并
// 拒收。ui_test_kit.py 生成的标记形如 `<pid>_<uuid8>`。
bool IsValidUiTestInstanceTag(const std::wstring &tag) {
  if (tag.empty()) {
    return false;
  }
  for (const wchar_t c : tag) {
    const bool ok = (c >= L'0' && c <= L'9') ||
                    (c >= L'A' && c <= L'Z') ||
                    (c >= L'a' && c <= L'z') || c == L'_' || c == L'-';
    if (!ok) {
      return false;
    }
  }
  return true;
}

}  // namespace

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
  // 先清错误码：空串时 GetEnvironmentVariableW 返回 0 且不保证写
  // GetLastError，下方靠它与 ERROR_ENVVAR_NOT_FOUND 区分。
  ::SetLastError(ERROR_SUCCESS);
  const DWORD ui_test_len = ::GetEnvironmentVariableW(
      L"AURADSP_UI_TEST_INSTANCE", ui_test_instance,
      static_cast<DWORD>(std::size(ui_test_instance)));
  // RV22-APP-53：GetEnvironmentVariableW 对「未设置」与「设为空串」都
  // 返回 0。空串是自动化误配（本意是测试实例），不得退回真实实例去
  // 激活开发者的真实窗口——用 ERROR_ENVVAR_NOT_FOUND 区分两者，
  // 空串按无效标记拒绝启动（与下方长度/字符集闸同口径）。
  if (ui_test_len == 0 && ::GetLastError() != ERROR_ENVVAR_NOT_FOUND) {
    ::OutputDebugStringW(L"AuraDSP: refusing to start - "
                         L"AURADSP_UI_TEST_INSTANCE is set but empty.\n");
    return EXIT_FAILURE;
  }
  // APP-34（2026-12-21）：值放不下缓冲区（返回值 >= 缓冲区长度）时缓冲
  // 内容未定义，不得据此构造 wstring；标记还会拼进互斥名与窗口标题，
  // 字符集非法会让 CreateMutexW 失败——单实例保护被静默绕过。无效标记
  // 直接拒绝启动：不能退回真实实例名，那会让测试进程去激活开发者的
  // 真实窗口。
  if (ui_test_len > 0 &&
      (ui_test_len >= static_cast<DWORD>(std::size(ui_test_instance)) ||
       !IsValidUiTestInstanceTag(ui_test_instance))) {
    ::OutputDebugStringW(L"AuraDSP: refusing to start - invalid "
                         L"AURADSP_UI_TEST_INSTANCE (too long or "
                         L"illegal characters).\n");
    return EXIT_FAILURE;
  }
  const bool is_ui_test_instance = ui_test_len > 0;
  const std::wstring window_title = is_ui_test_instance
      ? L"AuraDSP UI Test " + std::wstring(ui_test_instance)
      : L"AuraDSP";
  const std::wstring mutex_name = is_ui_test_instance
      ? L"Local\\AuraDSP_UI_Test_Mutex_" + std::wstring(ui_test_instance)
      : L"Local\\AuraDSP_SingleInstance_Mutex";
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, mutex_name.c_str());
  const DWORD mutex_error = ::GetLastError();
  if (!single_instance_mutex) {
    // APP-34（2026-12-21）：互斥体创建失败（名字非法 / 权限）。此前只比对
    // ERROR_ALREADY_EXISTS，失败被当成「没有别的实例」继续启动，单实例保护
    // 就此失效。这里显式失败：不启动第二个实例去抢音频设备。UI 测试实例
    // 不弹框（无人值守），以失败码退出，由自动化侧判不优雅退出。
    if (!is_ui_test_instance) {
      const std::wstring message =
          L"AuraDSP could not create its single-instance mutex "
          L"(error " + std::to_wstring(mutex_error) +
          L"). To keep multiple instances from fighting over audio "
          L"devices, the app will not start.";
      ::MessageBoxW(nullptr, message.c_str(), L"AuraDSP",
                     MB_OK | MB_ICONERROR);
    }
    return EXIT_FAILURE;
  }
  if (mutex_error == ERROR_ALREADY_EXISTS) {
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
