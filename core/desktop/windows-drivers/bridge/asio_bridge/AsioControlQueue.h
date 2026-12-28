// AsioControlQueue.h — ASIO 桥 STA 控制线程与有界等待（WIN-59，2026-12-28）。
//
// 背景见 AsioBridge.cpp 的 r57 P0 定罪：IASIO 是 Apartment 模型 COM 类，
// 全部 SDK/COM 控制面必须在同一条 STA 线程串行执行。旧实现 Run() 对
// 完成事件 WaitForSingleObject(INFINITE)，第三方驱动在控制线程里挂起时
// 调用方（Dart isolate / 桥控制锁）会被永久阻塞。现改为有界等待：
// 超时返回 kJobTimeout，调用方得到失败信号；挂起的 Job 故意留在堆上
// （控制线程恢复后仍会 SetEvent，不能提前释放/关闭句柄），以可控小泄漏
// 换不悬挂调用方。
#pragma once

#include <windows.h>

#include <atomic>
#include <functional>
#include <utility>

namespace asioctl {

constexpr DWORD kJobTimeoutMs = 5000;
constexpr int kJobTimeout = -100;
constexpr UINT kJobMsg = WM_APP + 0x51;

struct Job {
    std::function<int()> fn;
    int result = 0;
    HANDLE done = nullptr;
};

inline HANDLE g_thread = nullptr;
inline DWORD g_tid = 0;
inline HANDLE g_ready = nullptr;
inline INIT_ONCE g_once = INIT_ONCE_STATIC_INIT;

inline DWORD WINAPI ThreadMain(void*) {
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    MSG msg;
    PeekMessage(&msg, nullptr, WM_USER, WM_USER, PM_NOREMOVE);  // 先建队列
    SetEvent(g_ready);
    while (GetMessage(&msg, nullptr, 0, 0) > 0) {
        if (msg.message == kJobMsg) {
            Job* j = (Job*)msg.lParam;
            j->result = j->fn();
            SetEvent(j->done);
        } else {
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }
    }
    CoUninitialize();
    return 0;
}

inline BOOL CALLBACK InitCtl(PINIT_ONCE, PVOID, PVOID*) {
    g_ready = CreateEvent(nullptr, TRUE, FALSE, nullptr);
    g_thread = CreateThread(nullptr, 0, &ThreadMain, nullptr, 0, &g_tid);
    if (g_thread && g_ready) WaitForSingleObject(g_ready, kJobTimeoutMs);
    return TRUE;
}

// 在控制线程上同步执行 f 并返回其结果；超时返回 kJobTimeout。
// 投递失败（线程未起）时退化为调用线程直接执行——保持旧行为兜底。
template <typename F>
int Run(F&& f, DWORD timeoutMs = kJobTimeoutMs) {
    InitOnceExecuteOnce(&g_once, &InitCtl, nullptr, nullptr);
    if (!g_thread) return f();
    Job* j = new Job();
    j->fn = std::forward<F>(f);
    j->done = CreateEvent(nullptr, TRUE, FALSE, nullptr);
    if (!j->done) {
        int r = j->fn();
        delete j;
        return r;
    }
    if (!PostThreadMessage(g_tid, kJobMsg, 0, (LPARAM)j)) {
        CloseHandle(j->done);
        int r = j->fn();
        delete j;
        return r;
    }
    const DWORD wait = WaitForSingleObject(j->done, timeoutMs);
    if (wait == WAIT_OBJECT_0) {
        const int result = j->result;
        CloseHandle(j->done);
        delete j;
        return result;
    }
    // 超时：控制线程可能仍持有 j；不关闭 done、不 delete，避免 UAF/句柄复用。
    return kJobTimeout;
}

}  // namespace asioctl
