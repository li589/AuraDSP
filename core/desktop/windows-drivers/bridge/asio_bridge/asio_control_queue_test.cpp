// WIN-59（2026-12-28）：ASIO STA 控制队列有界等待单测。
// 正常任务返回结果；挂起任务在超时后返回 kJobTimeout 且不阻塞调用方；
// 控制线程恢复后后续任务仍可执行。
#include "AsioControlQueue.h"

#include <chrono>
#include <cstdio>

int main() {
    using namespace asioctl;
    const int normal = Run([]() -> int { return 42; }, 1000);
    if (normal != 42) {
        std::fprintf(stderr, "FAIL: normal job returned %d\n", normal);
        return 1;
    }
    const auto t0 = std::chrono::steady_clock::now();
    const int timedOut = Run([]() -> int { Sleep(300); return 7; }, 50);
    const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - t0).count();
    if (timedOut != kJobTimeout || elapsed > 250) {
        std::fprintf(stderr, "FAIL: timeout rc=%d elapsed=%lldms\n",
                     timedOut, static_cast<long long>(elapsed));
        return 1;
    }
    Sleep(350);
    const int after = Run([]() -> int { return 9; }, 1000);
    if (after != 9) {
        std::fprintf(stderr, "FAIL: post-timeout job returned %d\n", after);
        return 1;
    }
    std::puts("asio control queue: bounded wait + recovery");
    return 0;
}
