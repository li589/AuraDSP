#pragma once

// VST2 净室头（vendor/plugin-api/vst2/vst.h）无条件把
// VST_FUNCTION_INTERFACE 定义为 __cdecl——MSVC 习语，POSIX 编译器
// 无此关键字。x86-64 与 i386 的 Linux C 调用约定本就是 cdecl 语义，
// 空定义即等价。须在任何包含 vst.h 的 TU 之前生效（VST2 的两个
// 实现文件都先包含 win32_util.h，本头经其引入）。
#ifndef __cdecl
#define __cdecl
#endif
// win32_compat.h —— POSIX 平台的 Win32 最小兼容层（二期阶段一）。
//
// 定位与边界（与实施方案 §2 对齐）：
//   - formats 层的编辑器 GUI 代码按 Win32 窗口 API 书写。Linux 上
//     编辑器本体（X11 嵌入）是后续独立阶段；在此之前，本头提供
//     编辑器代码用到的类型/常量与**惰性**窗口 API（恒失败/无操作），
//     使非编辑器通路（扫描/加载/process）完整可用，编辑器入口则由
//     各 instance 的 showEditor 在非 Windows 显式返回不可用收口
//     （阶段三），不依赖本头的假句柄。
//   - 例外：GetSystemTimeAsFileTime 是 process 上下文（VST3 过程
//     数据的时间戳）在用的**非编辑器** API，这里给真实实现
//     （FILETIME 纪元换算），不是惰性桩。
//   - 编辑器阶段（2026-11-04）：窗口类 API 已由 plugin_gui_x11.cpp
//     以 X11 真实现（运行时 dlopen libX11.so.6，无构建期依赖；
//     无 X 环境时恒失败，与原桩行为一致地干净降级）。本头只留
//     声明与无调用方的惰性桩（SetParent/SendMessageW 等）。
//   - 本头只经 platform/posix 的 win32_util.h 间接引入，且仅在
//     Linux 构建的 include 路径中出现；Windows 构建永不包含。
#include <cstdint>
#include <cstring>
#include <chrono>
#include <ctime>
#include <pthread.h>
#include <sched.h>

typedef void* HWND;
typedef void* HMODULE;
typedef void* HINSTANCE;
typedef void* HANDLE;
typedef void* HMENU;
typedef void* HICON;
typedef void* HCURSOR;
typedef void* HBRUSH;
typedef uint32_t DWORD;
typedef uint32_t UINT;
typedef uintptr_t UINT_PTR;
typedef intptr_t INT_PTR;
typedef intptr_t LONG_PTR;
typedef uintptr_t WPARAM;
typedef intptr_t LPARAM;
typedef intptr_t LRESULT;
typedef int BOOL;
typedef uint8_t BYTE;
typedef uint16_t WORD;
typedef int32_t LONG;
typedef uint32_t ULONG;
typedef void* LPVOID;
typedef const wchar_t* LPCWSTR;
typedef wchar_t* LPWSTR;
typedef const char* LPCSTR;
typedef long HRESULT;

typedef struct tagRECT { LONG left, top, right, bottom; } RECT;
typedef struct tagPOINT { LONG x, y; } POINT;
typedef struct tagFILETIME { DWORD dwLowDateTime, dwHighDateTime; } FILETIME;
typedef struct tagMSG { HWND hwnd; UINT message; WPARAM wParam; LPARAM lParam; } MSG;

#define TRUE 1
#define FALSE 0
#define SW_HIDE 0
#define SW_SHOW 5
#define GWLP_USERDATA (-21)
#define GWL_STYLE (-16)
#define GW_CHILD 5
#define GW_HWNDNEXT 2
#define WM_CLOSE 0x0010
#define WM_PAINT 0x000F
#define WM_SIZE 0x0005
#define WM_QUIT 0x0012
#define WM_APP 0x8000
#define WS_OVERLAPPED 0x00000000L
#define WS_CAPTION 0x00C00000L
#define WS_SYSMENU 0x00080000L
#define WS_MINIMIZEBOX 0x00020000L
#define WS_MAXIMIZEBOX 0x00010000L
#define WS_THICKFRAME 0x00040000L

#define WS_OVERLAPPEDWINDOW 0x00CF0000L
#define HWND_TOP ((HWND)0)
#define HWND_TOPMOST ((HWND)-1)
#define HWND_NOTOPMOST ((HWND)-2)
#define CW_USEDEFAULT ((int)0x80000000)
#define SWP_NOSIZE 0x0001
#define SWP_NOMOVE 0x0002
#define SWP_NOZORDER 0x0004
#define SWP_NOACTIVATE 0x0010
#define SWP_FRAMECHANGED 0x0020
#define SWP_SHOWWINDOW 0x0040

// 窗口类 API：真实现在 plugin_gui_x11.cpp（X11，见文件头注）。
BOOL IsWindow(HWND hwnd);
HWND CreateWindowExW(DWORD exStyle, LPCWSTR className, LPCWSTR title,
                     DWORD style, int x, int y, int w, int h, HWND parent,
                     HMENU menu, HINSTANCE inst, LPVOID param);
BOOL DestroyWindow(HWND hwnd);
BOOL ShowWindow(HWND hwnd, int cmd);
BOOL SetWindowPos(HWND hwnd, HWND after, int x, int y, int w, int h, UINT flags);
INT_PTR SetWindowLongPtrW(HWND hwnd, int index, INT_PTR value);
INT_PTR GetWindowLongPtrW(HWND hwnd, int index);
LONG_PTR SetWindowLongPtr(HWND hwnd, int index, LONG_PTR value);
LONG_PTR GetWindowLongPtr(HWND hwnd, int index);
LONG GetWindowLongW(HWND hwnd, int index);
LONG GetWindowLong(HWND hwnd, int index);
UINT_PTR SetTimer(HWND hwnd, UINT_PTR id, UINT periodMs, void* proc);
BOOL KillTimer(HWND hwnd, UINT_PTR id);
BOOL GetClientRect(HWND hwnd, RECT* rc);
BOOL UpdateWindow(HWND hwnd);
BOOL MoveWindow(HWND hwnd, int x, int y, int w, int h, BOOL repaint);
BOOL AdjustWindowRect(RECT* rc, DWORD style, BOOL menu);
HWND GetWindow(HWND hwnd, UINT cmd);
BOOL SetForegroundWindow(HWND hwnd);
// PLG-74: Sleep must really sleep -- bypass lifecycle waits poll with
// Sleep(1); a no-op turned the in-flight wait into a busy spin that
// exhausted its iteration budget instantly and force-switched.
static inline void Sleep(DWORD ms) {
    if (ms == 0) { sched_yield(); return; }
    timespec ts{static_cast<time_t>(ms / 1000),
                static_cast<long>(ms % 1000) * 1000000L};
    while (nanosleep(&ts, &ts) != 0) {}
}
static inline HMODULE GetModuleHandleW(LPCWSTR) { return nullptr; }
// PLG-74: distinct nonzero id per thread (was constant 0, breaking
// thread-affinity comparisons). Hash of pthread_self, never 0.
static inline DWORD GetCurrentThreadId() {
    uintptr_t v = reinterpret_cast<uintptr_t>(pthread_self());
    v ^= v >> 33; v *= 0xff51afd7ed558ccdULL; v ^= v >> 33;
    DWORD id = static_cast<DWORD>(v);
    return id ? id : 1;
}
static inline DWORD GetLastError() { return 0; }
static inline HWND SetParent(HWND, HWND) { return nullptr; }
static inline BOOL InvalidateRect(HWND, const RECT*, BOOL) { return FALSE; }
static inline LRESULT SendMessageW(HWND, UINT, WPARAM, LPARAM) { return 0; }
static inline BOOL PostMessageW(HWND, UINT, WPARAM, LPARAM) { return FALSE; }

// 真实实现（非编辑器路径）：系统时间 → FILETIME（1601 纪元，
// 100ns 单位），供 VST3 process 的 systemTime 字段使用。
static inline void GetSystemTimeAsFileTime(FILETIME* ft) {
    if (!ft) return;
    const auto now = std::chrono::system_clock::now().time_since_epoch();
    const uint64_t ticks =
        static_cast<uint64_t>(
            std::chrono::duration_cast<std::chrono::microseconds>(now)
                .count()) *
            10ULL +
        116444736000000000ULL; // 1601 → 1970 纪元差（100ns 单位）
    ft->dwLowDateTime = static_cast<DWORD>(ticks & 0xFFFFFFFFULL);
    ft->dwHighDateTime = static_cast<DWORD>(ticks >> 32);
}

namespace auradsp {
// X11 编辑器事件/定时器分发（plugin_gui_x11.cpp）。由 POSIX
// ModulePumpThread 在登记过编辑器后周期调用（泵线程上执行，
// 与 Win32 版 DispatchMessageW 的线程亲和语义对齐：只处理调用
// 线程自有 X 连接上的窗口）。无窗口时近零开销早退。
void guiX11Dispatch();
bool guiX11HasWindows();
// 非阻塞窗口存活查询（try-lock；争用时按在册回答）。供状态轮询
// 路径使用，绝不等待 GUI 分发持有的窗口表锁。
bool guiX11IsWindowAlive(HWND hwnd);
} // namespace auradsp
