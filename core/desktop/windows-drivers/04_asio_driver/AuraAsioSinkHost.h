// AuraAsioSinkHost.h — ASIO 驱动 WASAPI 汇双缓冲交接（WIN-54）。
//
// 背景：端点切换时旧实现在 MMCSS RT 泵线程里 Close/Open WASAPI 汇
// （COM + Initialize，数十 ms dropout）。本宿主把 Open/Close 移到控制
// 线程：控制线程在空闲槽打开新汇后原子切换 active，再等泵释放旧槽
// 才 Close；泵每块只做无锁 Acquire/Release，绝不阻塞或做 COM 重开。
#pragma once

#include "AuraAsioWasapiSink.h"

#include <atomic>
#include <mutex>
#include <string>

class AuraAsioSinkHost {
public:
    AuraAsioSinkHost() = default;
    ~AuraAsioSinkHost() { CloseAll(); }
    AuraAsioSinkHost(const AuraAsioSinkHost&) = delete;
    AuraAsioSinkHost& operator=(const AuraAsioSinkHost&) = delete;

    // 控制线程：在空闲槽打开新汇并切换 active；旧槽待泵释放后关闭。
    // 打开失败保留旧汇（不打断当前输出）。
    bool Reload() {
        std::lock_guard<std::mutex> lock(reloadMutex_);
        const int oldIdx = active_.load(std::memory_order_acquire);
        const int newIdx = 1 - oldIdx;
        for (int i = 0; i < 200 && useCount_[newIdx].load(std::memory_order_acquire) != 0; ++i) {
            Sleep(1);
        }
        if (useCount_[newIdx].load(std::memory_order_acquire) != 0) return false;
        sinks_[newIdx].Close();
        if (!sinks_[newIdx].Open()) {
            sinks_[newIdx].Close();
            return false;
        }
        active_.store(newIdx, std::memory_order_release);
        for (int i = 0; i < 200 && useCount_[oldIdx].load(std::memory_order_acquire) != 0; ++i) {
            Sleep(1);
        }
        if (useCount_[oldIdx].load(std::memory_order_acquire) == 0) {
            sinks_[oldIdx].Close();
        }
        return true;
    }

    // 停止/销毁路径（泵已停）：关闭两槽。若仍有在途使用者则保留不关，
    // 用可控句柄泄漏换不可控崩溃。
    void CloseAll() {
        std::lock_guard<std::mutex> lock(reloadMutex_);
        for (int i = 0; i < 2; ++i) {
            for (int n = 0; n < 200 && useCount_[i].load(std::memory_order_acquire) != 0; ++n) {
                Sleep(1);
            }
            if (useCount_[i].load(std::memory_order_acquire) == 0) {
                sinks_[i].Close();
            }
        }
        active_.store(0, std::memory_order_release);
    }

    // 泵：取当前 active 槽并登记使用；控制线程切换后旧槽会等 Release。
    int Acquire() {
        for (;;) {
            const int idx = active_.load(std::memory_order_acquire);
            useCount_[idx].fetch_add(1, std::memory_order_acq_rel);
            if (active_.load(std::memory_order_acquire) == idx) return idx;
            useCount_[idx].fetch_sub(1, std::memory_order_acq_rel);
            YieldProcessor();
        }
    }

    AuraAsioWasapiSink* SinkAt(int idx) { return &sinks_[idx & 1]; }

    void Release(int idx) {
        useCount_[idx & 1].fetch_sub(1, std::memory_order_acq_rel);
    }

    bool IsOpen() const {
        const int idx = active_.load(std::memory_order_acquire);
        return sinks_[idx].IsOpen();
    }

    double GetTargetSampleRate() const {
        const int idx = active_.load(std::memory_order_acquire);
        return sinks_[idx].GetTargetSampleRate();
    }

    int GetTargetChannels() const {
        const int idx = active_.load(std::memory_order_acquire);
        return sinks_[idx].GetTargetChannels();
    }

    int GetValidBitsPerSample() const {
        const int idx = active_.load(std::memory_order_acquire);
        return sinks_[idx].GetValidBitsPerSample();
    }

    bool UsedConfiguredEndpoint() const {
        const int idx = active_.load(std::memory_order_acquire);
        return sinks_[idx].UsedConfiguredEndpoint();
    }

    uint64_t GetTotalFramesRendered() const {
        const int idx = active_.load(std::memory_order_acquire);
        return sinks_[idx].GetTotalFramesRendered();
    }

    std::wstring GetEndpointIdCopy() const {
        const int idx = active_.load(std::memory_order_acquire);
        return std::wstring(sinks_[idx].GetEndpointId());
    }

private:
    AuraAsioWasapiSink sinks_[2];
    std::atomic<int> active_{0};
    std::atomic<int> useCount_[2]{{0}, {0}};
    std::mutex reloadMutex_;
};
