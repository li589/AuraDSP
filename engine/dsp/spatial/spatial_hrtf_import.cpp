// spatial_hrtf_import.cpp — 用户 HRIR 导入/换入/方向选取（Phase 2）
//
// 契约：
//   - 控制线程调用 auradsp_hrtf_load 时即把 HRIR 重采样到引擎采样率
//     后写 staging（RV27-B-09），音频线程在块边界
//     (spatial_hrtf_commit_pending) 只做整行拷贝换入 active；
//   - DSP 线程只读 active，不分配/不加锁；
//   - 不内置任何第三方 HRIR，只有用户显式导入的数据。
#include "control_call_guard.h"
#include "dsp/spatial/spatial_hrtf.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <mutex>

#include "dsp/spatial/spatial_math.h"

#include "platform/port/time.h" /* now_ms：仅控制线程的自愈计时 */

namespace {
/* [PATCHED-AuraDSP P-124] RV18-ENG-17：步长由调用方按 (src_taps-1)/(dst_taps-1)
 * 预计算一次，逐 tap 只做乘法——旧写法每个 tap 一次浮点除法（RT 块首整表重采样）。 */
inline float linear_tap(const float* src, int src_taps, int dst_taps, int n,
                        float step) {
    if (src_taps <= 1 || dst_taps <= 1) return src[0];
    const float pos = (float)n * step;
    const int i0 = (int)pos;
    const int i1 = (i0 + 1 < src_taps - 1) ? i0 + 1 : src_taps - 1;
    const float frac = pos - (float)i0;
    return src[i0] * (1.0f - frac) + src[i1] * frac;
}

/* RV18-ENG-19（2026-12-21）：count/taps/rate 三元组打包成一次原子发布。
 * count ≤ 32、taps ≤ 128、rate < 2^18。 */
inline uint64_t pack_hrtf_meta(int count, int taps, int rate) {
    return static_cast<uint64_t>(static_cast<uint32_t>(count)) |
           (static_cast<uint64_t>(static_cast<uint32_t>(taps)) << 8) |
           (static_cast<uint64_t>(rate) << 16);
}

/* RV18-ENG-19（2026-12-21）+ Codex 评审 P2 订正（2026-12-21）：
 * inflight 是**拷贝者的所有权标志**，超时不得撤销在途拷贝者的所有权。
 *
 * 旧实现在超过 kHrtfInflightStuckMs 后 CAS 归零「自愈」。但若 RT 线程在拷贝
 * 期间被挂起超过阈值，控制侧会以为「没人拷贝」而写 staging（hrtf_stage_* 是
 * 普通 float 数组，非原子），与仍在读的拷贝者构成数据竞争 → HRTF 可能被写坏。
 * 超时无法证明拷贝者已退出，因此**只留痕、继续拒绝写 staging**。
 *
 * 拷贝者的作用域守卫（InflightGuard）保证正常退出必然归零，故「卡死」只可能
 * 意味着 RT 线程仍停在拷贝里——此时引擎本身已停摆，继续拒绝是正确行为；
 * 拷贝者退出后标志自然归零，下一次导入即可通过。
 * 返回 true = 仍在拷贝、调用方按 E_STATE 处理。 */
bool hrtf_inflight_busy(auradsp_handle h) {
    if (h->hrtf_commit_inflight.load(std::memory_order_acquire) == 0) {
        h->hrtf_inflight_since_ms.store(0, std::memory_order_relaxed);
        return false;
    }
    const uint64_t now = auradsp::platform::now_ms();
    const uint64_t since = h->hrtf_inflight_since_ms.load(std::memory_order_relaxed);
    if (since == 0) {
        h->hrtf_inflight_since_ms.store(now != 0 ? now : 1, std::memory_order_relaxed);
        return true;
    }
    if (now >= since && now - since < auradsp_handle_s::kHrtfInflightStuckMs) return true;
    /* 超时：只留痕，不撤销所有权（见上方注释）。
     * R4 登记纪律：token 必须在 kEngineReasonTokens 白名单内（三方同源）。
     * 自愈留痕属内部诊断，复用既有 'internal'，不再新增 token。
     * 起点重置 → 诊断按阈值周期节流，不逐次刷屏。 */
    set_error(h, "hrtf: internal (stuck commit-inflight; staging write refused)");
    h->hrtf_inflight_since_ms.store(now != 0 ? now : 1, std::memory_order_relaxed);
    return true;
}
}  // namespace

void spatial_hrtf_reset_history(auradsp_handle h) {
    if (!h) return;
    for (int s = 0; s < auradsp_handle_s::kSpatSpk; ++s) {
        std::memset(h->hrtf_hist[s], 0, sizeof(h->hrtf_hist[s]));
        h->hrtf_hist_pos[s] = 0;
    }
}

bool spatial_hrtf_pick(auradsp_handle h, float az, float el, int* out_index) {
    if (!h || !out_index) return false;
    const int count =
        h->hrtf_active_count.load(std::memory_order_relaxed);
    if (count <= 0) return false;
    float best = 1e30f;
    int best_idx = 0;
    for (int i = 0; i < count; ++i) {
        const float daz = std::fabs(spat_wrap_deg(az - h->hrtf_dir_az[i]));
        const float del = h->hrtf_dir_el[i] - el;
        // 方位权重略高于仰角：局部 HRIR 网格在水平方向通常更密。
        const float score = daz * daz + 1.5f * del * del;
        if (score < best) {
            best = score;
            best_idx = i;
        }
    }
    *out_index = best_idx;
    return true;
}

void spatial_hrtf_commit_pending(auradsp_handle h) {
    if (!h) return;
    if (!h->hrtf_clear_req.load(std::memory_order_acquire) &&
        !h->hrtf_commit_req.load(std::memory_order_acquire))
        return;
    /* RV18-ENG-07：drain 认领 CAS——RT 块首与控制侧（无音频块时同步
     * drain）只有一个能拷贝，另一个直接返回。H-2 语义不变：认领期间
     * inflight != 0，控制侧 load 拒绝写 staging。 */
    int expected = 0;
    if (!h->hrtf_commit_inflight.compare_exchange_strong(
            expected, 1, std::memory_order_acq_rel))
        return;
    struct InflightGuard {
        auradsp_handle h;
        ~InflightGuard() {
            h->hrtf_commit_inflight.store(0, std::memory_order_release);
        }
    } guard{h};
    if (h->hrtf_clear_req.exchange(false, std::memory_order_acq_rel)) {
        h->hrtf_active_meta.store(0, std::memory_order_release);
        h->hrtf_active_count.store(0, std::memory_order_release);
        spatial_hrtf_reset_history(h);
    }
    if (!h->hrtf_commit_req.exchange(false, std::memory_order_acq_rel))
        return;
    const int count =
        std::clamp(h->hrtf_stage_count.load(std::memory_order_relaxed), 0,
                   auradsp_handle_s::kHrtfMaxDirections);
    const int src_taps =
        std::clamp(h->hrtf_stage_taps.load(std::memory_order_relaxed), 0,
                   auradsp_handle_s::kHrtfMaxTaps);
    const int src_rate =
        h->hrtf_stage_rate.load(std::memory_order_relaxed);
    if (count <= 0 || src_taps <= 0 || src_rate <= 0) {
        h->hrtf_active_meta.store(0, std::memory_order_release);
        h->hrtf_active_count.store(0, std::memory_order_release);
        return;
    }
    const float fs = h->sample_rate > 0.0f ? (float)h->sample_rate : 48000.0f;
    int dst_taps = (int)((float)src_taps * fs / (float)src_rate + 0.5f);
    dst_taps = std::clamp(dst_taps, 8, auradsp_handle_s::kHrtfMaxTaps);
    /* RV27-B-09：load 已在控制线程把 staging 重采样到引擎采样率
     * （stage_rate == fs、stage_taps == dst_taps），RT 块首只剩整行
     * 拷贝+清尾，不再逐 tap 插值。rate 不符的 staging 只可能来自
     * 绕过 load 的内部直写，保留原重采样路径兜底。 */
    const bool pre_resampled = (src_rate == (int)fs && src_taps == dst_taps);
    /* [PATCHED-AuraDSP P-124] RV18-ENG-17：重采样步长整表只算一次。 */
    const float tap_step = (src_taps > 1 && dst_taps > 1)
        ? (float)(src_taps - 1) / (float)(dst_taps - 1) : 0.0f;
    for (int d = 0; d < count; ++d) {
        // 方向与 IR 都从 staging 换入 active；audio 线程只读 active。
        h->hrtf_dir_az[d] = h->hrtf_stage_az[d];
        h->hrtf_dir_el[d] = h->hrtf_stage_el[d];
        if (pre_resampled) {
            std::memcpy(h->hrtf_l[d], h->hrtf_stage_l[d],
                        sizeof(float) * (size_t)dst_taps);
            std::memcpy(h->hrtf_r[d], h->hrtf_stage_r[d],
                        sizeof(float) * (size_t)dst_taps);
        } else {
            for (int t = 0; t < dst_taps; ++t) {
                h->hrtf_l[d][t] = linear_tap(h->hrtf_stage_l[d], src_taps,
                                             dst_taps, t, tap_step);
                h->hrtf_r[d][t] = linear_tap(h->hrtf_stage_r[d], src_taps,
                                             dst_taps, t, tap_step);
            }
        }
        for (int t = dst_taps; t < auradsp_handle_s::kHrtfMaxTaps; ++t) {
            h->hrtf_l[d][t] = 0.0f;
            h->hrtf_r[d][t] = 0.0f;
        }
    }
    h->hrtf_active_taps.store(dst_taps, std::memory_order_relaxed);
    h->hrtf_active_rate.store((int32_t)fs, std::memory_order_relaxed);
    /* RV18-ENG-19：三元组一次发布；info 只读 meta，不会拼出「旧 count +
     * 新 taps/rate」的混合值（taps/rate 先于 count 写入）。 */
    h->hrtf_active_meta.store(
        pack_hrtf_meta(count, dst_taps, (int)fs), std::memory_order_release);
    h->hrtf_active_count.store(count, std::memory_order_release);
    spatial_hrtf_reset_history(h);
}

extern "C" int auradsp_hrtf_load(auradsp_handle h, const float* dirs,
                                 const float* left, const float* right,
                                 int count, int taps, int sample_rate) {
    if (!h || !dirs || !left || !right) return AURADSP_E_PARAM;
    /* RV27-B-01：在途守卫先于 ctrl_mutex——已进入的 load（含等锁）
     * 必须被 destroy 等待，destroy 后新到的直接拒绝。 */
    ControlCallGuard guard(h);
    if (!guard.ok()) return AURADSP_E_STATE;
    /* RV18-ENG-04：与 destroy/并发控制调用串行化（destroy 持 ctrl_mutex
     * 等在途控制调用后才释放 handle）。 */
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);
    if (!h->open.load(std::memory_order_relaxed) ||
        h->destroying.load(std::memory_order_relaxed))
        return AURADSP_E_STATE;
    if (count < 1 || count > auradsp_handle_s::kHrtfMaxDirections)
        return AURADSP_E_PARAM;
    if (taps < 8 || taps > auradsp_handle_s::kHrtfMaxTaps)
        return AURADSP_E_PARAM;
    if (sample_rate < 8000 || sample_rate > 192000)
        return AURADSP_E_PARAM;
    /* 2026-12-18（H-2）：提交未消费（commit_req）或 RT 正在拷贝（inflight）
     * 时都拒绝，避免控制线程与 RT 同时读写 staging。
     * RV18-ENG-19 + 评审订正：inflight 超时只记诊断、继续拒绝写 staging（不撤销
     * 拷贝者所有权，见 hrtf_inflight_busy）。 */
    if (h->hrtf_commit_req.load(std::memory_order_acquire) ||
        hrtf_inflight_busy(h))
        return AURADSP_E_STATE;
    int total = count * taps;
    const float* l = left;
    const float* r = right;
    for (int i = 0; i < total; ++i) {
        /* RV18-ENG-05：幅度健全性上限（不做归一化、不改正常数据电平）：
         * tap=1e30 卷积求和溢出 Inf/NaN 全静音；1e4 已远超任何真实
         * HRIR（含未归一化测量数据），超限视为坏数据拒绝。 */
        if (!std::isfinite(l[i]) || !std::isfinite(r[i]) ||
            std::fabs(l[i]) > 1.0e4f || std::fabs(r[i]) > 1.0e4f)
            return AURADSP_E_PARAM;
    }
    for (int d = 0; d < count; ++d) {
        const float az = dirs[d * 2 + 0];
        const float el = dirs[d * 2 + 1];
        if (!std::isfinite(az) || !std::isfinite(el) || std::fabs(az) > 180.0f ||
            std::fabs(el) > 90.0f)
            return AURADSP_E_PARAM;
    }
    /* RV27-B-09：控制线程先重采样到引擎采样率再写 staging，RT
     * commit 只拷贝。dst_taps/步长公式与原 commit 内完全同式，
     * active 数值逐值不变（同 linear_tap、同舍入）。 */
    const float fs = h->sample_rate > 0.0f ? (float)h->sample_rate : 48000.0f;
    int dst_taps = (int)((float)taps * fs / (float)sample_rate + 0.5f);
    dst_taps = std::clamp(dst_taps, 8, auradsp_handle_s::kHrtfMaxTaps);
    const float tap_step = (taps > 1 && dst_taps > 1)
        ? (float)(taps - 1) / (float)(dst_taps - 1) : 0.0f;
    for (int d = 0; d < count; ++d) {
        h->hrtf_stage_az[d] = dirs[d * 2 + 0];
        h->hrtf_stage_el[d] = dirs[d * 2 + 1];
        for (int t = 0; t < dst_taps; ++t) {
            h->hrtf_stage_l[d][t] =
                linear_tap(left + d * taps, taps, dst_taps, t, tap_step);
            h->hrtf_stage_r[d][t] =
                linear_tap(right + d * taps, taps, dst_taps, t, tap_step);
        }
        for (int t = dst_taps; t < auradsp_handle_s::kHrtfMaxTaps; ++t) {
            h->hrtf_stage_l[d][t] = 0.0f;
            h->hrtf_stage_r[d][t] = 0.0f;
        }
    }
    h->hrtf_stage_count.store(count, std::memory_order_relaxed);
    h->hrtf_stage_taps.store(dst_taps, std::memory_order_relaxed);
    h->hrtf_stage_rate.store((int)fs, std::memory_order_relaxed);
    h->hrtf_commit_req.store(true, std::memory_order_release);
    /* RV18-ENG-07：无音频块在途（暂停态）时同步 drain，否则提交永不
     * 消费、info 恒 0、二次导入恒 E_STATE。有块在途则留给 RT 块首。 */
    if (h->rt_in_flight.load(std::memory_order_seq_cst) == 0)
        spatial_hrtf_commit_pending(h);
    return AURADSP_OK;
}

extern "C" int auradsp_hrtf_clear(auradsp_handle h) {
    if (!h) return AURADSP_E_PARAM;
    ControlCallGuard guard(h);  // RV27-B-01
    if (!guard.ok()) return AURADSP_E_STATE;
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);  // RV18-ENG-04
    /* RV18-ENG-19：clear 也观测 inflight 起点（供诊断计时）；超时不撤销所有权。 */
    hrtf_inflight_busy(h);
    // 取消尚未被音频线程消费的提交，避免“刚 import 又 clear”时旧 profile
    // 在 clear 之后被换入。
    h->hrtf_commit_req.store(false, std::memory_order_release);
    h->hrtf_clear_req.store(true, std::memory_order_release);
    if (h->rt_in_flight.load(std::memory_order_seq_cst) == 0)
        spatial_hrtf_commit_pending(h);  // RV18-ENG-07 同 load
    return AURADSP_OK;
}

extern "C" int auradsp_hrtf_info(auradsp_handle h, int* count, int* taps,
                                 int* sample_rate) {
    if (!h) return AURADSP_E_PARAM;
    ControlCallGuard guard(h);  // RV27-B-01
    if (!guard.ok()) return AURADSP_E_STATE;
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);  // RV18-ENG-04
    /* RV18-ENG-19：三元组取自一次原子发布的打包值。逐个读三个原子量会在
     * 提交进行中拼出混合值（旧 count + 新 taps/rate）。 */
    const uint64_t meta = h->hrtf_active_meta.load(std::memory_order_acquire);
    if (count) *count = static_cast<int>(meta & 0xFFull);
    if (taps) *taps = static_cast<int>((meta >> 8) & 0xFFull);
    if (sample_rate)
        *sample_rate = static_cast<int>((meta >> 16) & 0x3FFFFull);
    return AURADSP_OK;
}
