// bridge_control_lock_test.cpp — S3-A1 / H3 原生桥控制锁并发/无死锁单测。
//
// 用假 legacy 实现包含生产 aurabridge_impl.h，验证：
//   1. start/stop 独占生命周期锁，不与任何控制调用重叠；
//   2. set_param 之间串行（保护桥几何事务），set_param_str 之间串行
//      （避免多组引擎交错编译）；
//   3. EEL 编译（set_param_str）期间 get_param / set_param 仍可完成，
//      音频泵回读不被编译阻塞；
//   4. 多线程混合调用不死锁、不出现生命周期重叠。
#include <atomic>
#include <chrono>
#include <cstdio>
#include <thread>
#include <vector>

static std::atomic<int> g_any{0};
static std::atomic<int> g_lifecycle{0};
static std::atomic<int> g_paramWrite{0};
static std::atomic<int> g_stringWrite{0};
static std::atomic<int> g_calls{0};
static std::atomic<int> g_lifecycleOverlap{0};
static std::atomic<int> g_otherDuringLifecycle{0};
static std::atomic<int> g_paramOverlap{0};
static std::atomic<int> g_stringOverlap{0};

static std::atomic<bool> g_blockString{false};
static std::atomic<bool> g_stringEntered{false};
static std::atomic<bool> g_releaseString{false};

static void Sleep1ms() {
    std::this_thread::sleep_for(std::chrono::milliseconds(1));
}

static void BeginWrite(std::atomic<int>& self, std::atomic<int>& overlap) {
    g_any.fetch_add(1, std::memory_order_acq_rel);
    if (g_lifecycle.load(std::memory_order_acquire) != 0) {
        g_otherDuringLifecycle.fetch_add(1, std::memory_order_relaxed);
    }
    if (self.fetch_add(1, std::memory_order_acq_rel) != 0) {
        overlap.fetch_add(1, std::memory_order_relaxed);
    }
}

static void EndWrite(std::atomic<int>& self) {
    g_calls.fetch_add(1, std::memory_order_relaxed);
    self.fetch_sub(1, std::memory_order_acq_rel);
    g_any.fetch_sub(1, std::memory_order_acq_rel);
}

static void EnterWrite(std::atomic<int>& self, std::atomic<int>& overlap) {
    BeginWrite(self, overlap);
    Sleep1ms();
    EndWrite(self);
}

static void EnterShared() {
    g_any.fetch_add(1, std::memory_order_acq_rel);
    if (g_lifecycle.load(std::memory_order_acquire) != 0) {
        g_otherDuringLifecycle.fetch_add(1, std::memory_order_relaxed);
    }
    Sleep1ms();
    g_calls.fetch_add(1, std::memory_order_relaxed);
    g_any.fetch_sub(1, std::memory_order_acq_rel);
}

static void EnterLifecycle() {
    g_lifecycle.fetch_add(1, std::memory_order_acq_rel);
    if (g_any.fetch_add(1, std::memory_order_acq_rel) != 0) {
        g_lifecycleOverlap.fetch_add(1, std::memory_order_relaxed);
    }
    Sleep1ms();
    g_calls.fetch_add(1, std::memory_order_relaxed);
    g_any.fetch_sub(1, std::memory_order_acq_rel);
    g_lifecycle.fetch_sub(1, std::memory_order_acq_rel);
}

extern "C" {
int fake_detect(char*, int) { return 0; }
int fake_stop(void) {
    EnterLifecycle();
    return 0;
}
int fake_status(char*, int) { return 0; }
int fake_set_param(const char*, int, const void*) {
    EnterWrite(g_paramWrite, g_paramOverlap);
    return 0;
}
int fake_set_param_str(const char*, const char*, int) {
    BeginWrite(g_stringWrite, g_stringOverlap);
    if (g_blockString.load(std::memory_order_acquire)) {
        g_stringEntered.store(true, std::memory_order_release);
        while (!g_releaseString.load(std::memory_order_acquire)) Sleep1ms();
    }
    Sleep1ms();
    EndWrite(g_stringWrite);
    return 0;
}
int fake_get_param(const char*, int, void*) {
    EnterShared();
    return 0;
}
int fake_get_param_str(const char*, char*, int) {
    EnterShared();
    return 0;
}
int fake_viz_read(void*, int) { return 0; }
int fake_pcm_read(void*, int) { return 0; }
int fake_bypass(int) {
    EnterShared();
    return 0;
}
int fake_test_start(int, const float*, int, int, int) {
    EnterShared();
    return 0;
}
int fake_test_stop(void) {
    EnterShared();
    return 0;
}
}

static int AbStartAdapt(const char*, const char*, const char*) {
    EnterLifecycle();
    return 0;
}

#define AB_LEGACY fake
#define AB_CAPS_JSON "{}"
#include "aurabridge_impl.h"

static bool WaitFlag(std::atomic<bool>& flag, int timeoutMs) {
    for (int i = 0; i < timeoutMs; ++i) {
        if (flag.load(std::memory_order_acquire)) return true;
        Sleep1ms();
    }
    return flag.load(std::memory_order_acquire);
}

int main() {
    bool ok = true;

    // 1) H3 回归：EEL 编译阻塞期间，get_param / set_param 仍可完成；
    //    start 必须等编译结束（生命周期独占）。
    g_blockString.store(true, std::memory_order_release);
    g_stringEntered.store(false, std::memory_order_release);
    g_releaseString.store(false, std::memory_order_release);
    std::thread tString([] { ab_set_param_str("liveprog.code", "x", 1); });
    if (!WaitFlag(g_stringEntered, 2000)) {
        std::fprintf(stderr, "set_param_str did not enter legacy call\n");
        g_blockString.store(false);
        g_releaseString.store(true);
        tString.join();
        return 1;
    }
    std::atomic<bool> getDone{false};
    std::atomic<bool> setDone{false};
    std::atomic<bool> startDone{false};
    std::thread tGet([&] {
        int v = 0;
        ab_get_param("x", 0, &v);
        getDone.store(true, std::memory_order_release);
    });
    std::thread tSet([&] {
        int v = 1;
        ab_set_param("x", 0, &v);
        setDone.store(true, std::memory_order_release);
    });
    const bool getOk = WaitFlag(getDone, 2000);
    const bool setOk = WaitFlag(setDone, 2000);
    std::thread tStart([&] {
        ab_start("", "", "");
        startDone.store(true, std::memory_order_release);
    });
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    const bool startBlocked = !startDone.load(std::memory_order_acquire);
    g_blockString.store(false, std::memory_order_release);
    g_releaseString.store(true, std::memory_order_release);
    tString.join();
    tGet.join();
    tSet.join();
    tStart.join();
    if (!getOk) {
        std::fprintf(stderr, "get_param blocked by set_param_str compile\n");
        ok = false;
    }
    if (!setOk) {
        std::fprintf(stderr, "set_param blocked by set_param_str compile\n");
        ok = false;
    }
    if (!startBlocked || !startDone.load(std::memory_order_acquire)) {
        std::fprintf(stderr, "start did not serialize with set_param_str\n");
        ok = false;
    }

    // 2) 数值写之间串行（保护桥几何事务）。
    {
        std::vector<std::thread> threads;
        for (int t = 0; t < 4; ++t) {
            threads.emplace_back([t] {
                int v = t;
                for (int i = 0; i < 40; ++i) ab_set_param("x", 0, &v);
            });
        }
        for (auto& th : threads) th.join();
    }

    // 3) 字符串写之间串行（避免多组引擎交错编译）。
    {
        std::vector<std::thread> threads;
        for (int t = 0; t < 4; ++t) {
            threads.emplace_back([t] {
                for (int i = 0; i < 20; ++i)
                    ab_set_param_str("liveprog.code", "x", 1);
            });
        }
        for (auto& th : threads) th.join();
    }

    // 4) 混合并发：生命周期独占、读写共享、无死锁。
    {
        constexpr int kThreads = 8;
        constexpr int kIters = 100;
        std::vector<std::thread> threads;
        threads.reserve(kThreads);
        for (int t = 0; t < kThreads; ++t) {
            threads.emplace_back([t] {
                int v = 0;
                char out[8] = {0};
                for (int i = 0; i < kIters; ++i) {
                    switch ((t + i) % 9) {
                        case 0:
                            ab_start("", "", "");
                            break;
                        case 1:
                            ab_stop();
                            break;
                        case 2:
                            ab_set_param("x", 0, &v);
                            break;
                        case 3:
                            ab_set_param_str("liveprog.code", "x", 1);
                            break;
                        case 4:
                            ab_bypass(1);
                            break;
                        case 5:
                            ab_get_param("x", 0, &v);
                            break;
                        case 6:
                            ab_get_param_str("x", out, (int)sizeof(out));
                            break;
                        case 7:
                            ab_test_start(1, nullptr, 0, 0, 0);
                            break;
                        default:
                            ab_test_stop();
                            break;
                    }
                }
            });
        }
        for (auto& th : threads) th.join();
    }

    if (g_lifecycleOverlap.load() != 0) {
        std::fprintf(stderr, "lifecycle overlap detected: %d\n",
                     g_lifecycleOverlap.load());
        ok = false;
    }
    if (g_otherDuringLifecycle.load() != 0) {
        std::fprintf(stderr, "control call overlapped lifecycle: %d\n",
                     g_otherDuringLifecycle.load());
        ok = false;
    }
    if (g_paramOverlap.load() != 0) {
        std::fprintf(stderr, "set_param overlap detected: %d\n",
                     g_paramOverlap.load());
        ok = false;
    }
    if (g_stringOverlap.load() != 0) {
        std::fprintf(stderr, "set_param_str overlap detected: %d\n",
                     g_stringOverlap.load());
        ok = false;
    }
    if (g_calls.load() == 0) {
        std::fprintf(stderr, "no legacy control calls executed\n");
        ok = false;
    }
    if (!ok) return 1;
    std::printf("bridge_control_lock_test ok: calls=%d lifecycle_overlap=0 "
                "param_overlap=0 string_overlap=0\n",
                g_calls.load());
    return 0;
}
