// bridge_control_lock_test.cpp — S3-A1 原生桥控制锁并发/无死锁单测。
//
// 用假 legacy 实现包含生产 aurabridge_impl.h，验证 ab_start/ab_stop/
// ab_set_param/ab_set_param_str/ab_bypass/ab_get_param/ab_get_param_str
// 在并发调用下严格串行（无重叠进入 legacy 实现），且多线程混合调用不死锁。
#include <atomic>
#include <chrono>
#include <cstdio>
#include <thread>
#include <vector>

static std::atomic<int> g_active{0};
static std::atomic<int> g_overlap{0};
static std::atomic<int> g_calls{0};

static void EnterLegacy() {
    if (g_active.fetch_add(1, std::memory_order_acq_rel) != 0) {
        g_overlap.fetch_add(1, std::memory_order_relaxed);
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(1));
    g_calls.fetch_add(1, std::memory_order_relaxed);
    g_active.fetch_sub(1, std::memory_order_acq_rel);
}

extern "C" {
int fake_detect(char*, int) { return 0; }
int fake_stop(void) {
    EnterLegacy();
    return 0;
}
int fake_status(char*, int) { return 0; }
int fake_set_param(const char*, int, const void*) {
    EnterLegacy();
    return 0;
}
int fake_set_param_str(const char*, const char*, int) {
    EnterLegacy();
    return 0;
}
int fake_get_param(const char*, int, void*) {
    EnterLegacy();
    return 0;
}
int fake_get_param_str(const char*, char*, int) {
    EnterLegacy();
    return 0;
}
int fake_viz_read(void*, int) { return 0; }
int fake_pcm_read(void*, int) { return 0; }
int fake_bypass(int) {
    EnterLegacy();
    return 0;
}
int fake_test_start(int, const float*, int, int, int) { return 0; }
int fake_test_stop(void) { return 0; }
}

static int AbStartAdapt(const char*, const char*, const char*) {
    EnterLegacy();
    return 0;
}

#define AB_LEGACY fake
#define AB_CAPS_JSON "{}"
#include "aurabridge_impl.h"

int main() {
    constexpr int kThreads = 8;
    constexpr int kIters = 200;
    std::vector<std::thread> threads;
    threads.reserve(kThreads);
    for (int t = 0; t < kThreads; ++t) {
        threads.emplace_back([t]() {
            int v = 0;
            char out[8] = {0};
            for (int i = 0; i < kIters; ++i) {
                switch ((t + i) % 7) {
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
                        ab_set_param_str("x", "y", 1);
                        break;
                    case 4:
                        ab_bypass(1);
                        break;
                    case 5:
                        ab_get_param("x", 0, &v);
                        break;
                    default:
                        ab_get_param_str("x", out, (int)sizeof(out));
                        break;
                }
            }
        });
    }
    for (auto& th : threads) th.join();
    if (g_overlap.load() != 0) {
        std::fprintf(stderr, "control lock overlap detected: %d\n",
                     g_overlap.load());
        return 1;
    }
    if (g_calls.load() == 0) {
        std::fprintf(stderr, "no legacy control calls executed\n");
        return 1;
    }
    std::printf("bridge_control_lock_test ok: calls=%d overlap=0\n",
                g_calls.load());
    return 0;
}
