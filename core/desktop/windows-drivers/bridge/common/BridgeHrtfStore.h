// BridgeHrtfStore.h — 桥侧用户 HRIR profile 缓存（W-07，2026-12-30）。
//
// 背景：Windows 桥模式（VM/VAIO/ASIO）的 DSP 跑在桥 DLL 自己的引擎句柄里，
// 本地音频 isolate 句柄不参与出声；HRIR profile 必须经 ab_hrtf_load 下发给
// 桥，并由桥在之后创建/重建引擎句柄时自动重放。三桥共用同一份纯数据缓存
// （最多 32 方向 × 128 taps × L/R ≈ 32KB），引擎调用仍由各桥自己做。
#pragma once

#include <cmath>
#include <cstring>
#include <mutex>

namespace aurabridge {

struct HrtfStore {
    static constexpr int kMaxDirections = 32;
    static constexpr int kMaxTaps = 128;

    // 校验并保存 profile。0=成功；-2=参数非法。
    int Load(const float* dirs, const float* left, const float* right,
             int count, int taps, int rate) {
        if (!dirs || !left || !right) return -2;
        if (count < 1 || count > kMaxDirections) return -2;
        if (taps < 8 || taps > kMaxTaps) return -2;
        if (rate < 8000 || rate > 192000) return -2;
        const int total = count * taps;
        for (int i = 0; i < count * 2; ++i) {
            if (!std::isfinite(dirs[i])) return -2;
        }
        for (int i = 0; i < total; ++i) {
            if (!std::isfinite(left[i]) || !std::isfinite(right[i]))
                return -2;
        }
        std::lock_guard<std::mutex> lk(mu_);
        std::memcpy(dirs_, dirs, sizeof(float) * count * 2);
        std::memcpy(left_, left, sizeof(float) * total);
        std::memcpy(right_, right, sizeof(float) * total);
        count_ = count;
        taps_ = taps;
        rate_ = rate;
        has_ = true;
        return 0;
    }

    // 清除已保存 profile（不触碰引擎；调用方另行对活句柄调用 hrtf_clear）。
    void Clear() {
        std::lock_guard<std::mutex> lk(mu_);
        has_ = false;
        count_ = 0;
        taps_ = 0;
        rate_ = 0;
    }

    bool Has() const {
        std::lock_guard<std::mutex> lk(mu_);
        return has_;
    }

    // 拷出一份快照给引擎调用（避免持锁跨 DLL 调用）。
    bool Snapshot(float* dirs, float* left, float* right, int* count,
                  int* taps, int* rate) const {
        std::lock_guard<std::mutex> lk(mu_);
        if (!has_ || count_ <= 0 || taps_ <= 0) return false;
        const int total = count_ * taps_;
        std::memcpy(dirs, dirs_, sizeof(float) * count_ * 2);
        std::memcpy(left, left_, sizeof(float) * total);
        std::memcpy(right, right_, sizeof(float) * total);
        *count = count_;
        *taps = taps_;
        *rate = rate_;
        return true;
    }

    // 便捷：把当前 profile 应用到单个引擎句柄（loadFn/clearFn 可为空）。
    // 返回 1=已应用，0=无 profile/无函数指针，<0=引擎拒绝。
    template <typename LoadFn, typename ClearFn>
    int ApplyToEngine(void* engine, LoadFn loadFn, ClearFn clearFn) const {
        if (!engine || !loadFn) return 0;
        float dirs[kMaxDirections * 2];
        float left[kMaxDirections * kMaxTaps];
        float right[kMaxDirections * kMaxTaps];
        int count = 0, taps = 0, rate = 0;
        if (!Snapshot(dirs, left, right, &count, &taps, &rate)) return 0;
        const int rc = loadFn(engine, dirs, left, right, count, taps, rate);
        if (rc == 0) return 1;
        // 引擎拒绝坏 profile 时退回参数化 HRTF，不留半套 staging。
        if (clearFn) clearFn(engine);
        return -1;
    }

private:
    mutable std::mutex mu_;
    bool has_ = false;
    int count_ = 0;
    int taps_ = 0;
    int rate_ = 0;
    float dirs_[kMaxDirections * 2] = {};
    float left_[kMaxDirections * kMaxTaps] = {};
    float right_[kMaxDirections * kMaxTaps] = {};
};

}  // namespace aurabridge
