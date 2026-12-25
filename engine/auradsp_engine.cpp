/*
 * auradsp_engine.c — AuraDSP Engines 统一 C ABI 实现（Desktop v1）
 *
 * 包装 engine/legacy（纯 C 算法核，原 vendor/libjamesdsp 收编而来，见
 * engine/legacy/PATCHES.md 的 14 条补丁登记；溯源见 source/ORIGIN.md、vendor/ORIGIN.md）。
 * 参数语义与 Android 侧 JamesDspEngine（AIDL VendorParamId 透传）对齐：
 *   bass.enable/bass.gain/reverb.preset/stereo.mix/eq.enable/post.gain
 * 新增桌面侧参数：
 *   limiter.enable / mode.latency（ADR-002 三档守卫）/ channels.mode（ADR-003，Phase A 仅 stereo）
 *
 * 延迟模型（48kHz，依据 ADR-002；后续以实测修正）：
 *   T0: bass(0) tube(0) stereo(<1) eq(0) limiter(~2) post.gain(0)
 *   T1: crossfeed(~3) ddc(~6)
 *   T2: reverb(~30) convolver(IR 长度) compressor(~85, FFTSIZE_DRS/2@48k) arbMag(分块)
 *
 * RT 契约：process() 无 malloc/锁/IO；频谱每 latency 检测间隔计算一次，
 * 结果写 SPSC 环（引擎只写，UI 只读）。
 */
#include "auradsp_engine.h"
#include "chain/channel_map.h"
#include "dsp/spatial/spatial_hrtf.h"
#include "engine_internal.h"
#include "geometry_snapshot.h"
#include "platform/port/env.h"
#include "plugins/integration/plugin_chain_adapter.h"

#include <atomic>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <chrono>
#include <mutex>
#include <new>
#include <thread>

#if defined(_M_X64) || defined(__x86_64__) || defined(_M_IX86) || defined(__i386__)
#include <xmmintrin.h>
#endif

/* M14 test-only gate (see engine_internal.h). */
std::atomic<int> g_auradspCtrlTestGate{0};
std::atomic<int> g_auradspCtrlTestGateEntered{0};

namespace {

/* 进程级全局初始化（NSEEL JIT 运行时），引用计数（对齐 Android 侧做法） */
std::mutex g_global_mutex;
int g_global_ref = 0;

/* [P2 静音门控] 读环境变量（create 控制线程一次性；不进 RT 路径）。
 * 平台差异已收敛到 port/env.h。 */
bool read_env(const char* name, char* buf, size_t cap) {
    return auradsp::platform::get_env(name, buf, cap);
}

/* [P2 静音门控] 门控状态推进（RT 线程，无锁无分配）。
 * 进入条件：输入连续静音 ≥ hold 且**本块输出残量** ≤ -120 dBFS（混响/延迟
 * 尾巴必须真的衰减完，否则切零会听到断崖）。退出只在块首输入扫描处发生。 */
void gate_update(auradsp_handle h, float in_peak, float out_peak, int frames) {
    if (!h->gate_enabled) {
        h->gate_active.store(false, std::memory_order_relaxed);
        h->gate_silent_frames = 0;
        h->gate_idle_frames = 0;
        return;
    }
    if (h->gate_active.load(std::memory_order_relaxed)) {
        h->gate_idle_frames += frames;
        return;
    }
    if (in_peak <= h->gate_peak_thresh) {
        if (h->gate_silent_frames < h->gate_hold_frames) {
            h->gate_silent_frames += frames;
            if (h->gate_silent_frames > h->gate_hold_frames)
                h->gate_silent_frames = h->gate_hold_frames;
        }
    } else {
        h->gate_silent_frames = 0;
    }
    if (h->gate_silent_frames >= h->gate_hold_frames &&
        out_peak <= h->gate_resid_thresh) {
        h->gate_active.store(true, std::memory_order_relaxed);
        h->gate_idle_frames = 0;
    }
}

}  // namespace

/* NOTE: external linkage — called cross-TU (probe). */
bool global_init() {
    std::lock_guard<std::mutex> lk(g_global_mutex);
    if (g_global_ref == 0) {
        JamesDSPGlobalMemoryAllocation();
        WDL_fft_init();
    }
    ++g_global_ref;
    return true;
}

void global_unref() {
    std::lock_guard<std::mutex> lk(g_global_mutex);
    if (g_global_ref > 0) --g_global_ref;
    /* 有意不调用 JamesDSPGlobalMemoryDeallocation：NSEEL 卸载期风险 > 退出前泄漏 */
}

/* 调用方必须持有 h->ctrl_mutex。只发布 pending，绝不从控制线程改 active。
 * layout/output 与 channels/mode 同属完整几何：任一字段变化都推进代号；
 * pending 值写入 Params（getter 立即回读），active 值由 RT 块边界切换。 */
static auradsp_status request_geometry_locked(auradsp_handle h, int32_t channels,
                                              int32_t mode, int32_t layout,
                                              int32_t output,
                                              uint64_t* generation) {
    if (!h || (channels != 2 && channels != 4 && channels != 6 && channels != 8) ||
        (mode != 0 && mode != 1) || layout != 0 ||
        output < 0 || output > 2) {
        return AURADSP_E_PARAM;
    }
    const uint64_t current =
        h->pending_generation.load(std::memory_order_seq_cst);
    const int32_t old_channels = h->pending_channels.load(std::memory_order_seq_cst);
    const int32_t old_mode = h->pending_mode.load(std::memory_order_seq_cst);
    const int32_t old_layout = h->p.channels_layout.load(std::memory_order_seq_cst);
    const int32_t old_output = h->p.spatial_output.load(std::memory_order_seq_cst);
    if (current != 0 && old_channels == channels && old_mode == mode &&
        old_layout == layout && old_output == output) {
        /* 相同完整几何不制造新代，也不重新 arm reset；宿主继续等待当前
         * pending 激活即可，不会被自身重复请求永久卡在过渡块。 */
        if (generation) *generation = current;
        return AURADSP_OK;
    }
    uint64_t next = 0;
    if (!auradsp_detail::next_geometry_generation(current, &next)) {
        return AURADSP_E_STATE;  /* 0 或耗尽：失败关闭，绝不回绕压掉真实变更。 */
    }
    /* 整个控制侧准备期间 pending generation 保持哨兵 0。RT 只能保留旧
     * active；channel hint、reverb/liveprog 重配与 reset_req 全部就绪后，
     * 才最后发布新代号。 */
    auradsp_detail::begin_geometry_publication(h->pending_generation);
    h->pending_channels.store(channels, std::memory_order_seq_cst);
    h->pending_mode.store(mode, std::memory_order_seq_cst);
    h->p.channels_layout.store(layout, std::memory_order_seq_cst);
    h->p.spatial_output.store(output, std::memory_order_seq_cst);
    if (old_channels != channels) {
        const int32_t old_def = (int32_t)ch_mask_no_lfe_for(old_channels);
        const int32_t new_def = (int32_t)ch_mask_no_lfe_for(channels);
        if (h->p.dyneq_channels.load(std::memory_order_relaxed) == old_def)
            h->p.dyneq_channels.store(new_def, std::memory_order_relaxed);
        if (h->p.exciter_channels.load(std::memory_order_relaxed) == old_def)
            h->p.exciter_channels.store(new_def, std::memory_order_relaxed);
        auradsp::plugin_chain_set_channel_hint(h, channels);
    }
    if (old_channels != channels || old_mode != mode ||
        old_layout != layout || old_output != output) {
        compute_latency(h, &h->latency_ms);
        reset_channel_state(h, next);  /* 最后置 reset_req；下一次激活同块消费。 */
        /* 几何切换会改变 comp 的消费路径率（立体声/离散/双耳折叠）。
         * 仅靠 comp.* 参数钩子重提交，会让已启用的 comp 一直使用旧表。 */
        if (h->p.comp_enable.load(std::memory_order_relaxed)) {
            apply_comp(h);
        }
    }
    if (!auradsp_detail::finish_geometry_publication(h->pending_generation, next))
        return AURADSP_E_STATE;
    if (generation) *generation = next;
    return AURADSP_OK;
}

/* 宿主可见几何投影（generation/channels/mode）：generation 唯一标识完整
 * 几何（含内部 layout/output），因此 expected 匹配 generation 即匹配完整
 * 快照；pending/active 的完整比较见 geometry_equal。 */
static bool geometry_matches_expected(
    const auradsp_detail::GeometrySnapshot& snapshot,
    const auradsp_geometry& expected) {
    return snapshot.generation == expected.generation &&
           snapshot.channels == expected.channels &&
           snapshot.mode == expected.mode;
}

static bool geometry_equal(const auradsp_detail::GeometrySnapshot& a,
                           const auradsp_detail::GeometrySnapshot& b) {
    return a.generation == b.generation && a.channels == b.channels &&
           a.mode == b.mode && a.layout == b.layout && a.output == b.output;
}

static bool geometry_valid(const auradsp_geometry& g) {
    return g.generation != 0 &&
           (g.channels == 2 || g.channels == 4 || g.channels == 6 ||
            g.channels == 8) &&
           (g.mode == 0 || g.mode == 1);
}

/* [PATCHED-AuraDSP P-060] Shared cleanup for partial create and destroy.
 * APP1-20 修法二：拆出资源释放，destroy 在持有 lp_compile_mutex 时释放
 * 引擎资源，再在锁外 delete h（避免持锁销毁 mutex）。 */
static void cleanup_handle_resources(auradsp_handle h) {
    if (!h) return;
    auradsp::plugin_chain_reset(h);
    arbmag_pool_free(h);
    eq_pool_free(h);
    delete[] h->fft_scratch;
    delete[] h->hann;
    delete[] h->viz_hist;
    delete[] h->eq_in_hist;
    delete[] h->pcm_hist;
    delete[] h->shelf_scratch;
    delete[] h->conv_scratch;
    delete[] h->mx_scratch;
    delete[] h->mx_stereo;
    delete[] h->haas_ring;
    free(h->lp_code);
    h->lp_code = nullptr;
    mc_liveprog_destroy(h->mc_lp);
    h->mc_lp = nullptr;
    free(h->lp_mc_code);
    h->lp_mc_code = nullptr;
    free(h->eq_curve);
    h->eq_curve = nullptr;
    free(h->arbmag_string);
    h->arbmag_string = nullptr;
}

static void cleanup_handle(auradsp_handle h) {
    if (!h) return;
    cleanup_handle_resources(h);
    delete h;
}

/* M14：控制调用在途守卫。先计数再复检 destroying：destroy 置位后等待
 * ctrl_in_flight 归零，因此已进入并等待 ctrl_mutex/lp_compile_mutex 的调用
 * 不会被 delete 抢先；destroy 开始后新到的调用直接返回 E_STATE。 */
struct ControlCallGuard {
    auradsp_handle h;
    bool entered = false;

    explicit ControlCallGuard(auradsp_handle handle) : h(handle) {
        if (!h) return;
        h->ctrl_in_flight.fetch_add(1, std::memory_order_seq_cst);
        if (h->destroying.load(std::memory_order_seq_cst)) {
            h->ctrl_in_flight.fetch_sub(1, std::memory_order_seq_cst);
            return;
        }
        entered = true;
        if (g_auradspCtrlTestGate.load(std::memory_order_acquire)) {
            g_auradspCtrlTestGateEntered.store(1, std::memory_order_release);
            while (g_auradspCtrlTestGate.load(std::memory_order_acquire)) {
                std::this_thread::sleep_for(std::chrono::microseconds(100));
            }
            g_auradspCtrlTestGateEntered.store(0, std::memory_order_release);
        }
    }

    ~ControlCallGuard() {
        if (entered) h->ctrl_in_flight.fetch_sub(1, std::memory_order_seq_cst);
    }

    ControlCallGuard(const ControlCallGuard&) = delete;
    ControlCallGuard& operator=(const ControlCallGuard&) = delete;

    bool ok() const { return entered; }
};

/* ================= ABI 实现 ================= */

extern "C" {

const char* auradsp_version(void) { return AURADSP_VERSION; }
uint32_t    auradsp_abi(void) { return AURADSP_ABI; }

auradsp_handle auradsp_create(float sample_rate, int max_block_frames) {
    if (!std::isfinite(sample_rate) || std::floor(sample_rate) != sample_rate ||
        sample_rate < 8000 || sample_rate > 192000) return nullptr;
    if (max_block_frames <= 0 || max_block_frames > 16384) return nullptr;
    if (!global_init()) return nullptr;

    /* 失败路径的全局引用回收（2026-10-31 审查修复）：create 内所有
     * return nullptr 分支此前都漏了 global_unref()，失败一次引用计数永久 +1。
     * RAII 守卫让任意早退自动回收，成功时解除。 */
    struct GlobalRefGuard {
        bool armed = true;
        ~GlobalRefGuard() { if (armed) global_unref(); }
    } ref_guard;

    auto* h = new (std::nothrow) auradsp_handle_s();
    if (!h) return nullptr;
    h->sample_rate = sample_rate;
    h->max_block = max_block_frames;
    if (!auradsp::plugin_chain_prepare(h, sample_rate, (uint32_t)max_block_frames)) {
        cleanup_handle(h);
        return nullptr;
    }
    h->fft_scratch = new (std::nothrow) float[kVizFftMax];
    h->hann = new (std::nothrow) float[kVizFftMax];
    if (!h->fft_scratch || !h->hann) {
        cleanup_handle(h);
        return nullptr;
    }
    h->viz_hist = new (std::nothrow) float[kVizFftMax * 2]();
    if (!h->viz_hist) {
        cleanup_handle(h);
        return nullptr;
    }
    /* [EQ tap] 第二条环形历史。分配失败不算致命：emit_viz 里对 nullptr
     * 已有分支，eq_in_spectrum 保持全 0，UI 会退回旧的全链输出谱。 */
    h->eq_in_hist = new (std::nothrow) float[kVizFftMax * 2]();
    /* [PCM tap] same non-fatal policy as eq_in_hist (pcm_read stays 0). */
    h->pcm_hist = new (std::nothrow) float[kPcmHistFrames * 2]();
    h->shelf_scratch = new (std::nothrow) float[(size_t)max_block_frames * 2]();
    if (!h->shelf_scratch) {
        cleanup_handle(h);
        return nullptr;
    }
    h->conv_scratch = new (std::nothrow) float[(size_t)max_block_frames * 2]();
    if (!h->conv_scratch) {
        cleanup_handle(h);
        return nullptr;
    }
    h->mx_scratch = new (std::nothrow) float[(size_t)max_block_frames * kMxMaxChannels]();
    h->mx_stereo = new (std::nothrow) float[(size_t)max_block_frames * 2]();
    if (!h->mx_scratch || !h->mx_stereo) {
        cleanup_handle(h);
        return nullptr;
    }
    /* Haas 延迟环：25ms 上限 + 一块余量，清零（开轮即录制，无陈旧音频 burst） */
    h->haas_ring_len = (int)(0.025 * sample_rate) + max_block_frames + 64;
    h->haas_ring = new (std::nothrow) float[(size_t)h->haas_ring_len * 2]();
    if (!h->haas_ring) {
        cleanup_handle(h);
        return nullptr;
    }

    /* B5 后续：arbmag 逐声道池（句柄级，create 分配；失败不算致命——
     * pool 的空位在 process 侧永远直通，与 legacy 上游构造失败容忍一致）。 */
    arbmag_pool_alloc(h);
    eq_pool_alloc(h);

    /* 注意：P-005 的 scratch 绑定必须放在 JamesDSPInit 之后——
     * JamesDSPInit 内部 memset(jdsp, 0, sizeof) 会清掉提前写入的指针 */

    for (int i = 0; i < kVizFftMax; ++i) h->hann[i] = 0.0f;
    rebuild_hann(h, kVizFftDefault);
    /* 产出间隔按实际 fs 归一到 33ms（≈30Hz）。
     * UI 侧默认 vizFps=20、每 50ms 拉一次且只取最新帧——旧实现 100Hz
     * 发射（fs/100）意味着约 70% 的双路 4096 点 FFT + 32 带映射在 RT
     * 线程上白算。30Hz 仍高于 UI 消费上限，不产生可见空档；44.1k/96k
     * 同样按 fs 归一。
     * 不用 std::max：Windows 头把 max 定义成宏，会把 std::max 展开坏
     * （MSVC C2589）。 */
    int viz_int = (int)(h->sample_rate / 30.0 + 0.5);
    if (viz_int < 1) viz_int = 1;
    h->viz_interval.store(viz_int);

    for (int i = 0; i < 8; ++i) {
        h->p.input_ch_gain[i].store(1.0f);
    }
    /* WP0 脚手架：逐声道输出补偿默认 0 dB（WP5 消费；显式覆盖让
     * tools/gen_param_contract.py 能取到数组默认）。 */
    for (int i = 0; i < 8; ++i) {
        h->p.post_gain_ch[i].store(0.0f);
    }
    /* [P2 静音门控] hold=2000ms；AURADSP_GATE=0 关闭；AURADSP_GATE_DB 覆盖
     * 静音判定阈值（默认 -90 dBFS）。create 为控制线程，读环境安全。 */
    h->gate_hold_frames = (int)(2.0f * sample_rate);
    if (h->gate_hold_frames < 1) h->gate_hold_frames = 1;
    {
        char env[32];
        if (read_env("AURADSP_GATE", env, sizeof(env)) && env[0] == '0')
            h->gate_enabled = false;
        if (read_env("AURADSP_GATE_DB", env, sizeof(env))) {
            float db = (float)atof(env);
            if (db < -140.0f) db = -140.0f;
            if (db > 0.0f) db = 0.0f;
            h->gate_peak_thresh = powf(10.0f, db * 0.05f);
        }
    }
    const float default_comp_freq[7] = {95.0f, 200.0f, 400.0f, 800.0f, 1600.0f, 3400.0f, 7500.0f};
    for (int i = 0; i < 7; ++i) {
        h->p.comp_freq[i].store(default_comp_freq[i]);
        h->p.comp_gain[i].store(-0.35f);
        h->p.comp_band_thr[i].store(-18.0f);
        h->p.comp_band_ratio[i].store(4.0f);
        h->p.comp_band_knee[i].store(0.0f);
        h->p.comp_band_attack[i].store(0.14f);
        h->p.comp_band_release[i].store(0.14f);
        h->p.comp_band_enable[i].store(1);
        h->p.comp_band_solo[i].store(0);
        h->p.comp_band_mute[i].store(0);
    }

    std::unique_lock<std::mutex> lk(h->ctrl_mutex);
    /* [PATCHED-AuraDSP P-060] Initial ASRC/work storage is mandatory. */
    if (!JamesDSPInit(&h->jdsp, max_block_frames, sample_rate)) {
        lk.unlock();
        cleanup_handle(h);
        return nullptr;
    }
    /* P-005：scratch 绑定（必须在 memset 之后）+ 默认纯湿（=上游行为） */
    h->jdsp.auraConvScratch = h->conv_scratch;
    h->jdsp.auraConvWet = 1.0f;
    h->jdsp.auraConvDry = 0.0f;
    h->jdsp.auraConvMixUsed = 0;
    JamesDSPInitFxGains(&h->jdsp);
    LiveProgSetChannels(&h->jdsp, h->channel_count.load()); /* [PATCHED-AuraDSP P-038] 同步声道数环境 */
    /* 多声道 EEL 脚本级宿主（方案 B）：与 jdsp 并行构造，环境口径一致。 */
    h->mc_lp = mc_liveprog_create(sample_rate, h->channel_count.load());
    shelf_recalc(h);
    filter_recalc(h);
    apply_params_locked(h);
    /* WP1：MC FDN 混响 RT 状态显式复位（create 时尚未 open，直接清）。 */
    mc_reverb_reset(h);
    /* 空间音效 RT 状态显式复位（含新增的源/耳 pinna、mix/headazim 平滑器）。
     * 控制线程一次性开销，RT 无影响。 */
    spatial_reset(h);
    /* Lookahead Limiter RT 状态显式复位与初始化 */
    h->mc_limiter_la_len = (int)(0.0015 * sample_rate + 0.5);
    if (h->mc_limiter_la_len < 1) h->mc_limiter_la_len = 1;
    if (h->mc_limiter_la_len > auradsp_handle_s::kLimLookaheadMax)
        h->mc_limiter_la_len = auradsp_handle_s::kLimLookaheadMax;

    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->mc_limiter_env[c] = 1.0f;
        h->mc_limiter_la_env[c] = 1.0f;
        h->mc_limiter_la_pos[c] = 0;
        h->mc_limiter_dq_head[c] = 0;
        h->mc_limiter_dq_count[c] = 0;
        h->mc_limiter_prev[c][0] = 0.0f;
        h->mc_limiter_prev[c][1] = 0.0f;
        for (int k = 0; k < auradsp_handle_s::kLimLookaheadMax; ++k) {
            h->mc_limiter_la_buf[c][k] = 0.0f;
            h->mc_limiter_gain_buf[c][k] = 1.0f;
        }
    }
    for (int c = 0; c < kMxMaxChannels; ++c)
        h->mc_limiter_dq_len[c] = 0;
    h->mc_limiter_la_active = false;   /* T1：前瞻上升沿检测初值 */
    h->open.store(true);
    h->state.store(AURADSP_STATE_PROCESSING);
    ref_guard.armed = false;
    return h;
}

void auradsp_destroy(auradsp_handle h) {
    if (!h) return;
    /* ENG-10: stop admitting new RT blocks, then drain in-flight ones
     * (bounded: a wedged RT thread must not hang the host forever;
     * after the bound we proceed, as the old code did unconditionally).
     * Host contract (header): no new calls of any kind once destroy
     * starts; this drain covers blocks already inside process. */
    h->destroying.store(true, std::memory_order_seq_cst);
    for (int waited_us = 0;
         h->rt_in_flight.load(std::memory_order_seq_cst) > 0 &&
         waited_us < 2000000;
         waited_us += 100) {
        std::this_thread::sleep_for(std::chrono::microseconds(100));
    }
    /* M14：等待已进入的控制调用退出（含等待 lp_compile_mutex/ctrl_mutex
     * 的调用）。不设上界：提前 delete 会 UAF；控制调用自身有界，最终会
     * 释放计数。destroy 开始后新到的控制调用由 ControlCallGuard 拒绝。 */
    while (h->ctrl_in_flight.load(std::memory_order_seq_cst) > 0) {
        std::this_thread::sleep_for(std::chrono::microseconds(100));
    }
    {
        /* APP1-20 修法二：先等在途 EEL 编译（锁序 lp_compile_mutex ->
         * ctrl_mutex），再释放引擎资源；delete h 在锁外。 */
        std::lock_guard<std::mutex> compile_lk(h->lp_compile_mutex);
        {
            std::lock_guard<std::mutex> lk(h->ctrl_mutex);
            if (h->open.load()) {
                JamesDSPFree(&h->jdsp);
                h->open.store(false);
            }
        }
        cleanup_handle_resources(h);
    }
    delete h;
    global_unref();
}

auradsp_status auradsp_request_geometry(auradsp_handle h, int32_t channels,
                                        int32_t mode, uint64_t* generation) {
    if (!h) return AURADSP_E_PARAM;
    ControlCallGuard guard(h);
    if (!guard.ok()) return AURADSP_E_STATE;
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);
    return request_geometry_locked(
        h, channels, mode,
        h->p.channels_layout.load(std::memory_order_relaxed),
        h->p.spatial_output.load(std::memory_order_relaxed), generation);
}

auradsp_status auradsp_get_active_geometry(auradsp_handle h,
                                           auradsp_geometry* out) {
    if (!h || !out) return AURADSP_E_PARAM;
    ControlCallGuard guard(h);
    if (!guard.ok()) return AURADSP_E_STATE;
    auradsp_detail::GeometrySnapshot snapshot;
    if (!auradsp_detail::load_active_geometry_snapshot(
            h->active_generation, h->active_channels, h->active_mode,
            h->active_layout, h->active_output, &snapshot))
        return AURADSP_E_STATE;
    out->generation = snapshot.generation;
    out->channels = snapshot.channels;
    out->mode = snapshot.mode;
    return AURADSP_OK;
}

static auradsp_status process_impl(auradsp_handle h, const float* in, float* out,
                                   int frames,
                                   const auradsp_geometry* expected) {
    /* ABI 是公开边界：空缓冲指针在内部 FFI 契约里虽不会出现，但违规调用
     * 会直接踩空；一次分支换内存安全（RT 开销可忽略）。 */
    if (!h || !in || !out || frames <= 0) return AURADSP_E_PARAM;
    /* ENG-10: in-flight bracket for destroy's drain. seq_cst on both
     * sides (Dekker): either destroy sees this block in rt_in_flight
     * and waits, or this block sees destroying and bails. */
    struct InFlightGuard {
        auradsp_handle h;
        ~InFlightGuard() {
            h->rt_in_flight.fetch_sub(1, std::memory_order_seq_cst);
        }
    };
    h->rt_in_flight.fetch_add(1, std::memory_order_seq_cst);
    InFlightGuard in_flight{h};
    if (h->destroying.load(std::memory_order_seq_cst))
        return AURADSP_E_STATE;
    if (!h->open.load(std::memory_order_acquire)) return AURADSP_E_STATE;
    /* 2026-12-18（审查 M-8）：HRIR staging 提交/清除必须在每个音频块入口消费，
     * 不能只放在 spatial 处理路径——否则 spatial.enable=0 时导入永不生效，
     * 且第二次导入恒 E_STATE。无请求时 commit_pending 只做一次原子交换。 */
    spatial_hrtf_commit_pending(h);
    /* RV18-ENG-09：RT 状态清理请求在块首统一消费——双耳路径先 spatial
     * 后立体声链时不再晚一块；旁路/门控/下混失败等早退路径也不再
     * 累积未消费的请求位。 */
    front_state_reset_rt(h);
    if (expected && !geometry_valid(*expected)) return AURADSP_E_PARAM;

    /* [PATCHED-AuraDSP P-059] 两个公共 RT 入口共用此嵌套 guard；编译/
     * 初始化路径不经过 process_impl，因此合法 @init 矩阵预计算不受影响。 */
    aura_eel_rt_guard rt_guard;

    /* expected 入口只允许处理 expected 自身：它必须等于当前 active（宿主
     * 已按该宽度备缓冲），或等于完整 pending（宿主用足够 scratch 推进）。
     * 两者皆不符时在触碰任何样本前返回 E_STATE，从协议上消除查询/process
     * 竞态下把新宽度解释进旧精确缓冲的可能。 */
    auradsp_detail::GeometrySnapshot active;
    if (!auradsp_detail::load_active_geometry_snapshot(
            h->active_generation, h->active_channels, h->active_mode,
            h->active_layout, h->active_output, &active))
        return AURADSP_E_STATE;
    auradsp_detail::GeometrySnapshot pending;
    const bool have_pending = auradsp_detail::load_pending_geometry_snapshot(
        h->pending_generation, h->pending_channels, h->pending_mode,
        h->p.channels_layout, h->p.spatial_output, &pending);
    const auto activate_pending = [&] {
        h->channel_count.store(pending.channels, std::memory_order_seq_cst);
        h->p.channels_mode.store(pending.mode, std::memory_order_seq_cst);
        h->active_layout.store(pending.layout, std::memory_order_seq_cst);
        h->active_output.store(pending.output, std::memory_order_seq_cst);
        auradsp_detail::publish_active_geometry_snapshot(
            h->active_generation, h->active_channels, h->active_mode,
            h->active_layout, h->active_output, pending.generation,
            pending.channels, pending.mode, pending.layout, pending.output);
        active = pending;
    };
    if (expected) {
        const bool matches_active = geometry_matches_expected(active, *expected);
        const bool matches_pending =
            have_pending && geometry_matches_expected(pending, *expected);
        if (!matches_active && !matches_pending) return AURADSP_E_STATE;
        if (matches_pending && !matches_active) activate_pending();
    } else if (have_pending && !geometry_equal(pending, active)) {
        activate_pending();
    }

    /* reset_req 绑定目标代：旧 active 不能吞掉准备中或竞争到来的新代 reset。
     * claim 与恢复均为定常时间；CAS 只防止恢复旧值时覆盖控制侧刚写入的新值。 */
    if (auradsp_detail::claim_geometry_reset(h->reset_req, active.generation))
        reset_channel_state_rt(h);

    /* [ENG-03 2026-12-22] 流边界请求块首消费（几何代号消费同位）：
     * 清粘滞与 upmix_hold，本块即按新流内容重新判定路由；置
     * latch_reconfig_req 让控制入口 drain 收敛 reverb 归属/延迟。
     * 不清逐声道 DSP 状态。exchange 定常时间、零分配/锁。 */
    if (h->stream_boundary_req.exchange(0, std::memory_order_acq_rel) != 0) {
        h->mx_true_mc_latched.store(0, std::memory_order_relaxed);
        for (int c = 0; c < kMxMaxChannels; ++c) h->upmix_hold[c] = 0;
        h->latch_reconfig_req.store(1, std::memory_order_release);
    }

    /* 内存安全防御：防御驱动层 frames > max_block 导致的 scratch 堆缓冲区溢出 */
    const int frames_in = frames;
    if (frames > h->max_block) frames = h->max_block;
    /* E-03：给控制侧延迟计算留一个无竞争的设备域块长快照。 */
    h->lat_block_frames.store(frames, std::memory_order_relaxed);

    ScopedFtzDazGuard ftzGuard;
    const int st = h->state.load(std::memory_order_relaxed);

    /* [ADR-003 Phase A] 多声道：先把 M 声道下混成立体声，处理完再上混回 M。
     * ch<=2 时整段跳过，立体声路径与改造前逐字节一致。 */
    const int ch = h->channel_count.load(std::memory_order_relaxed);
    /* 审查 L4：截断后输出尾部清零——尾部不在处理范围内，违规调用方
     * 读到的是旧数据而非本块结果；ch 已知后、任一处理分支之前执行。 */
    if (frames_in > frames) {
        std::memset(out + (size_t)frames * (size_t)ch, 0,
                    (size_t)(frames_in - frames) * (size_t)ch * sizeof(float));
    }
    const bool multichannel = (ch > 2);
    h->last_block_ch.store(ch, std::memory_order_relaxed);   /* [Phase B] emit_viz 填 channel_count；与 ch_out_peak 同块同源 */

    /* [P2 静音门控] 非处理态（旁路/停止）一律直通，门控状态清零重来——
     * 旁路时若沿用 gated 会把用户音频吞成零。 */
    if (st != AURADSP_STATE_PROCESSING) {
        h->gate_active.store(false, std::memory_order_relaxed);
        h->gate_silent_frames = 0;
        h->gate_idle_frames = 0;
    }
    /* gated：整条效果链跳过，直出零。输入扫描是这里唯一的工作量，用于
     * 「信号回来当块退出」（无淡入）。 */
    if (h->gate_active.load(std::memory_order_relaxed)) {
        float in_peak = 0.0f;
        const int n_in = frames * ch;
        for (int i = 0; i < n_in; ++i) {
            const float a = fabsf(in[i]);
            if (a > in_peak) in_peak = a;
        }
        if (in_peak > h->gate_peak_thresh) {
            h->gate_active.store(false, std::memory_order_relaxed);
            h->gate_silent_frames = 0;
            h->gate_idle_frames = 0;
        } else {
            memset(out, 0, (size_t)frames * (size_t)ch * sizeof(float));
            /* 上限封顶（与 gate_silent_frames 同口径）：48k 连续静音
             * 12.4 小时后 int 会溢出成 UB，仅为诊断字段。 */
            if (h->gate_idle_frames < (1 << 30)) h->gate_idle_frames += frames;
            h->input_lvl_in_l = h->input_lvl_in_r = -120.0f;
            h->input_lvl_out_l = h->input_lvl_out_r = -120.0f;
            for (int i = 0; i < AURADSP_STAGE_MAX; ++i) {
                h->stage_peak_l[i] = 0.0f;
                h->stage_peak_r[i] = 0.0f;
                for (int c = 0; c < AURADSP_CH_MAX; ++c)
                    h->stage_peak_ch[i][c] = 0.0f;
            }
            for (int i = 0; i < AURADSP_VENDOR_STAGES; ++i) {
                h->jdsp.stagePeakL[i] = 0.0f;
                h->jdsp.stagePeakR[i] = 0.0f;
            }
            h->gr_limiter.store(0.0f, std::memory_order_relaxed);
            h->gr_comp.store(0.0f, std::memory_order_relaxed);
            for (int i = 0; i < 7; ++i)
                h->gr_comp_band[i].store(0.0f, std::memory_order_relaxed);
            h->gr_gate.store(0.0f, std::memory_order_relaxed);
            for (int i = 0; i < 3; ++i)
                h->gr_dyneq[i].store(0.0f, std::memory_order_relaxed);
            /* 频谱/EQ 输入历史同样写零：emit_viz 照常产出（UI 回落不冻结），
             * 且不会把 gated 前的最后一窗能量冻在频谱上。 */
            memset(h->shelf_scratch, 0, (size_t)frames * 2 * sizeof(float));
            viz_write(h, h->shelf_scratch, frames, 2);
            if (h->eq_in_hist) viz_write_eq_in(h, h->shelf_scratch, frames);
            h->frames_since_viz += frames;
            int vizIntG = h->viz_interval.load(std::memory_order_relaxed);
            if (vizIntG < 64) vizIntG = 480;
            if (h->frames_since_viz >= vizIntG) {
                h->frames_since_viz %= vizIntG;
                emit_viz(h);
            }
            return AURADSP_OK;
        }
    }

    /* [Input Gate: 顺序钉死在最前端] 全通道总输入增益 × 单通道平衡 */
    const float in_gain_db = h->p.input_gain.load(std::memory_order_relaxed);
    const float master_lin = (in_gain_db == 0.0f) ? 1.0f : powf(10.0f, in_gain_db * 0.05f);

    if (multichannel && h->mx_scratch) {
        if (st != AURADSP_STATE_PROCESSING) {
            /* 非处理态：直通但清洗非有限值（否则 NaN 会绕过全部 DSP 直达 DAC） */
            const int n = frames * ch;
            for (int i = 0; i < n; ++i)
                out[i] = std::isfinite(in[i]) ? in[i] : 0.0f;
            return AURADSP_OK;
        }
        /* 多声道输入级处理：缩放写入 mx_scratch 并统计本级 IN / OUT 电平 */
        float pk_in_l = 0.0f, pk_in_r = 0.0f;
        float pk_out_l = 0.0f, pk_out_r = 0.0f;
        /* [Phase B 多声道电平] per-channel 输入峰值（增益前）→ stage 12 槽位，
         * 与 stereo 的 input_lvl_in 语义严格一致。 */
        float pk_in_ch[AURADSP_CH_MAX] = {};
        /* 门控输出 per-channel 峰值（增益后）→ stage 13 槽位（第四
         * 十七轮 S5）：矩阵模式下 stereo 链不写 stage_peak_ch[13]，
         * 输入卡的输出行只能靠这里——本级输出即 mx_scratch 全宽
         * 实测（下混之前），与 stage 12 同为链首全宽口径。离散
         * 模式下 MC 链的 sample_stage_peak_mc(13) 会以同语义覆
         * 写，两路一致。 */
        float pk_out_ch[AURADSP_CH_MAX] = {};
        for (int i = 0; i < frames; ++i) {
            for (int c = 0; c < ch; ++c) {
                const float s_raw = in[i * ch + c];
                const float s_in = std::isfinite(s_raw) ? s_raw : 0.0f;
                const float bal = (c < 8) ? h->p.input_ch_gain[c].load(std::memory_order_relaxed) : 1.0f;
                const float s_out = s_in * (master_lin * bal);
                h->mx_scratch[i * ch + c] = s_out;
                const float a_in = fabsf(s_in);
                const float a_out = fabsf(s_out);
                if (c == 0) {
                    if (a_in > pk_in_l) pk_in_l = a_in;
                    if (a_out > pk_out_l) pk_out_l = a_out;
                } else if (c == 1) {
                    if (a_in > pk_in_r) pk_in_r = a_in;
                    if (a_out > pk_out_r) pk_out_r = a_out;
                }
                if (c < AURADSP_CH_MAX && a_in > pk_in_ch[c]) pk_in_ch[c] = a_in;
                if (c < AURADSP_CH_MAX && a_out > pk_out_ch[c]) pk_out_ch[c] = a_out;
            }
        }
        h->input_lvl_in_l = pk_in_l > 1e-6f ? 20.0f * log10f(pk_in_l) : -120.0f;
        h->input_lvl_in_r = pk_in_r > 1e-6f ? 20.0f * log10f(pk_in_r) : -120.0f;
        h->input_lvl_out_l = pk_out_l > 1e-6f ? 20.0f * log10f(pk_out_l) : -120.0f;
        h->input_lvl_out_r = pk_out_r > 1e-6f ? 20.0f * log10f(pk_out_r) : -120.0f;
        for (int c = 0; c < ch && c < AURADSP_CH_MAX; ++c) h->stage_peak_ch[12][c] = pk_in_ch[c];
        for (int c = ch; c < AURADSP_CH_MAX; ++c) h->stage_peak_ch[12][c] = 0.0f; /* 声道数下降时清陈旧槽 */
        for (int c = 0; c < ch && c < AURADSP_CH_MAX; ++c) h->stage_peak_ch[13][c] = pk_out_ch[c];
        for (int c = ch; c < AURADSP_CH_MAX; ++c) h->stage_peak_ch[13][c] = 0.0f;

        /* [审查 L18 2026-11-25] 离散/矩阵两模式的 viz tap 后移到
         * MC LiveProg 之后（见分发后 tap 块），两分支只登记待写。 */
        bool mcVizTap = false;
        bool mcVizPeak = false;
        /* BUG-S01：扬声器输出目标下禁止把多声道端点折叠成“仅 FL/FR”。
         * spatial.output：0=auto/旧行为、1=耳机、2=扬声器。 */
        const int spatialOutput =
            h->active_output.load(std::memory_order_relaxed);
        const bool binaural =
            h->p.spatial_binaural.load(std::memory_order_relaxed) != 0 &&
            h->p.spatial_enable.load(std::memory_order_relaxed) != 0 &&
            spatialOutput != 2 &&
            h->channel_count.load(std::memory_order_relaxed) >= 4 &&
            h->mx_stereo && h->shelf_scratch;
        if (binaural) {
            /* B1：6/8ch → 双耳立体声，再复用完整立体声链；
             * 输出写回 FL/FR，其余声道置零（物理立体声端点取 FL/FR）。 */
            spatial_binaural_process(h, h->mx_scratch, h->mx_stereo, frames, ch);
            process_stereo_chain(h, h->mx_stereo, h->shelf_scratch, frames, true);
            for (int i = 0; i < frames; ++i) {
                out[i * ch + 0] = h->shelf_scratch[i * 2];
                out[i * ch + 1] = h->shelf_scratch[i * 2 + 1];
                for (int c = 2; c < ch; ++c) out[i * ch + c] = 0.0f;
            }
            h->frames_since_viz += frames;
            mcVizTap = true;
        } else {
            const int mode = h->p.channels_mode.load(std::memory_order_relaxed);
            /* [L-9 2026-12-22 / BUG-S02 Phase 0] 真多声道源即使 UI 选了
             * 矩阵模式，也走离散链；矩阵只留给 FL/FR 立体声内容上混。
             * 判定为流级粘滞：本流首块一旦检出 FL/FR 之外声道有活动，
             * 后续块（含环绕静默间隙）固定沿用离散链，避免两条链前置
             * 处理差异在块边界来回切换出可闻突变。粘滞锁在拓扑重置
             * （reset_channel_state[_rt]）时清零重判。 */
            bool routeDiscrete = (mode == 1);
            if (!routeDiscrete) {
                if (h->mx_true_mc_latched.load(std::memory_order_relaxed) != 0) {
                    routeDiscrete = true;
                } else if ([&] {
                               /* [RV22 A-06] 判定读增益前逐声道峰值
                                * pk_in_ch（源内容口径），不读已乘
                                * master/balance 的 mx_scratch——阈值
                                * 不随用户增益漂移。阈值同
                                * mx_has_true_multichannel 的 1e-4。 */
                               for (int c = 2; c < ch && c < AURADSP_CH_MAX; ++c)
                                   if (pk_in_ch[c] > 1e-4f) return true;
                               return false;
                           }()) {
                    h->mx_true_mc_latched.store(1, std::memory_order_relaxed);
                    /* 粘滞翻转可能改变混响归属与 comp 消费路径率：
                     * 交控制安全入口（get/set_param、延迟查询、viz_read）
                     * 消费重配，RT 内不做表重建。 */
                    h->latch_reconfig_req.store(1, std::memory_order_release);
                    routeDiscrete = true;
                }
            }
            if (routeDiscrete) {
                /* 模式 1 / 真多声道：离散多声道独立处理
                 * (Phase B: Category A 独立单声道滤波 + Category B 声场保持) */
                process_multichannel_chain(h, h->mx_scratch, out, frames, ch);
                h->frames_since_viz += frames;
                mcVizTap = true;
            } else {
                /* 模式 0: 矩阵混音 (Phase A 修复版: 彻底解决左右环绕串扰与镜像颠倒) */
                if (!mx_downmix(h, h->mx_scratch, h->shelf_scratch, frames, ch) || !h->mx_stereo) {
                    memcpy(out, in, (size_t)frames * ch * sizeof(float));
                    return AURADSP_OK;
                }
                /* BUG-S04：真多声道内容在矩阵模式下再跑虚拟器，会把
                 * 折叠后的 L/R 虚拟化后又上混回环绕（双重声像/串扰）。
                 * 扬声器目标下直接跳过 spatial；耳机目标保留旧语义，
                 * 直到 ③ 双耳路径为其提供正确入口。 */
                const bool skipMatrixSpatial =
                    ch >= 4 && spatialOutput == 2;
                /* [ADR-010] 本链输出随后上混：中置按 C=0.7071*(L+R) 回填
                 * （c9e1ba62），只看 L/R 限幅后中置仍可到门限的 1.414 倍。
                 * 把「本块是否回填中置」交给链尾限幅器做上混感知检波；中置
                 * 不回填（纯立体声内容）时不启用，不因此多压。 */
                const bool upmixFollows =
                    mx_center_will_refill(h, h->mx_scratch, frames, ch);
                process_stereo_chain(h, h->shelf_scratch, h->mx_stereo,
                                     frames, skipMatrixSpatial, upmixFollows);
                mx_upmix(h, out, h->mx_stereo, frames, ch);
                /* BUG-S03：LFE/环绕不经过立体声链末级（post gain/限幅/
                 * 安全卫士），上混后必须在出口补一道全声道卫士。 */
                output_safety_guard(out, frames * ch);
                h->frames_since_viz += frames;
                /* tap 后移至 MC LiveProg 后（L18）；tap 面仍是
                 * mx_upmix 后真实写进设备的 out 全声道——旧口径取
                 * 下混立体声时 LFE 直通不折入、LFE-only 内容频谱
                 * 恒空（第四十一轮 user 实测坐实）。 */
                mcVizTap = true;
                mcVizPeak = true;
            }
        }
        /* 多声道 EEL 脚本级（方案 B）：模式分发后的母带位——脚本看到
         * 全链处理完成的最终多声道信号。未使能/未编译时逐字节直通。 */
        if (h->mc_lp) mc_liveprog_process(h->mc_lp, out, frames, ch);
        /* [L-22 2026-12-22] MC LiveProg 是链尾最后一个可写入者；只有它
         * 启用时才需要第二道全声道卫士（各分支链内已各有 final guard）。
         * 无 MC LiveProg 时跳过，矩阵路径不再对同一块重复全扫。 */
        if (h->mc_lp) output_safety_guard(out, frames * ch);
        /* [审查 L18 2026-11-25] viz tap 本体：频谱历史与逐声道峰值
         * （viz_write 内填 ch_out_peak）须含 MC LiveProg 贡献，与
         * 立体声路径口径一致（其 LiveProg 在链内、tap 在链后）。
         * 此前 tap 在脚本之前，脚本对频谱/峰值不可见。双耳分支的
         * tap 是 shelf_scratch 立体声渲染面、不经本块，保持原位。 */
        if (mcVizTap) {
            if (binaural) {
                for (int i = 0; i < frames; ++i) {
                    h->shelf_scratch[i * 2]     = out[i * ch];
                    h->shelf_scratch[i * 2 + 1] = out[i * ch + 1];
                }
                viz_write(h, h->shelf_scratch, frames, 2);
            } else {
                viz_write(h, out, frames, ch);
                if (mcVizPeak) viz_scan_out_peak(h, out, frames, ch);
            }
        }
        int vizInt = h->viz_interval.load(std::memory_order_relaxed);
        if (vizInt < 64) vizInt = 480;
        if (h->frames_since_viz >= vizInt) {
            h->frames_since_viz %= vizInt;
            emit_viz(h);
        }
        /* [P2 静音门控] 用本块实测输入/输出峰值推进门控（多声道取全通道）。 */
        {
            float pk_in_max = 0.0f, pk_out_max = 0.0f;
            for (int c = 0; c < ch && c < AURADSP_CH_MAX; ++c) {
                if (pk_in_ch[c] > pk_in_max) pk_in_max = pk_in_ch[c];
                const float pk_c = h->ch_out_peak[c].load(std::memory_order_relaxed);
                if (pk_c > pk_out_max) pk_out_max = pk_c;
            }
            gate_update(h, pk_in_max, pk_out_max, frames);
        }
        return AURADSP_OK;
    }

    if (st != AURADSP_STATE_PROCESSING) {
        const int n = frames * 2;
        for (int i = 0; i < n; ++i)
            out[i] = std::isfinite(in[i]) ? in[i] : 0.0f;
        return AURADSP_OK;
    }
    /* 立体声输入级处理：写入 shelf_scratch 作为链前置工作区 */
    const float g0 = master_lin * h->p.input_ch_gain[0].load(std::memory_order_relaxed);
    const float g1 = master_lin * h->p.input_ch_gain[1].load(std::memory_order_relaxed);
    float pk_in_l = 0.0f, pk_in_r = 0.0f;
    float pk_out_l = 0.0f, pk_out_r = 0.0f;
    for (int i = 0; i < frames; ++i) {
        const float raw_l = in[i * 2];
        const float raw_r = in[i * 2 + 1];
        const float in_l = std::isfinite(raw_l) ? raw_l : 0.0f;
        const float in_r = std::isfinite(raw_r) ? raw_r : 0.0f;
        const float out_l = in_l * g0;
        const float out_r = in_r * g1;
        h->shelf_scratch[i * 2]     = out_l;
        h->shelf_scratch[i * 2 + 1] = out_r;
        const float a_in_l = fabsf(in_l);
        const float a_in_r = fabsf(in_r);
        const float a_out_l = fabsf(out_l);
        const float a_out_r = fabsf(out_r);
        if (a_in_l > pk_in_l) pk_in_l = a_in_l;
        if (a_in_r > pk_in_r) pk_in_r = a_in_r;
        if (a_out_l > pk_out_l) pk_out_l = a_out_l;
        if (a_out_r > pk_out_r) pk_out_r = a_out_r;
    }
    h->input_lvl_in_l = pk_in_l > 1e-6f ? 20.0f * log10f(pk_in_l) : -120.0f;
    h->input_lvl_in_r = pk_in_r > 1e-6f ? 20.0f * log10f(pk_in_r) : -120.0f;
    h->input_lvl_out_l = pk_out_l > 1e-6f ? 20.0f * log10f(pk_out_l) : -120.0f;
    h->input_lvl_out_r = pk_out_r > 1e-6f ? 20.0f * log10f(pk_out_r) : -120.0f;

    process_stereo_chain(h, h->shelf_scratch, out, frames);
    h->frames_since_viz += frames;
    viz_write(h, out, frames, 2);
    int vizInt2 = h->viz_interval.load(std::memory_order_relaxed);
    if (vizInt2 < 64) vizInt2 = 480;
    if (h->frames_since_viz >= vizInt2) {
        h->frames_since_viz %= vizInt2;
        emit_viz(h);
    }
    gate_update(h,
                pk_in_l > pk_in_r ? pk_in_l : pk_in_r,
                h->ch_out_peak[0].load(std::memory_order_relaxed) >
                        h->ch_out_peak[1].load(std::memory_order_relaxed)
                    ? h->ch_out_peak[0].load(std::memory_order_relaxed)
                    : h->ch_out_peak[1].load(std::memory_order_relaxed),
                frames);
    return AURADSP_OK;
}

void auradsp_process(auradsp_handle h, const float* in, float* out, int frames) {
    (void)process_impl(h, in, out, frames, nullptr);
}

auradsp_status auradsp_stream_boundary(auradsp_handle h) {
    if (!h) return AURADSP_E_PARAM;
    ControlCallGuard guard(h);
    if (!guard.ok()) return AURADSP_E_STATE;
    /* 同步清旧 latch_reconfig_req：翻转遗留的重配请求对应旧流，
     * RT 消费边界时会重新置位让 drain 按新流收敛。 */
    h->latch_reconfig_req.store(0, std::memory_order_release);
    h->stream_boundary_req.store(1, std::memory_order_release);
    return AURADSP_OK;
}

auradsp_status auradsp_remap_channels(
    const float* src, int32_t src_channels, float* dst, int32_t dst_channels,
    int32_t frames, int32_t mode) {
    if (!src || !dst || src == dst || src_channels < 1 || src_channels > 8 ||
        dst_channels < 1 || dst_channels > 8 || frames < 0 ||
        (mode != 0 && mode != 1)) {
        return AURADSP_E_PARAM;
    }
    if (frames == 0) return AURADSP_OK;
    if (src_channels == dst_channels) {
        std::memcpy(dst, src,
                    (size_t)frames * (size_t)src_channels * sizeof(float));
    } else if (mode != 0) {
        if (dst_channels < src_channels) {
            chmap_gather_discrete(src, src_channels, dst, dst_channels, frames);
        } else {
            chmap_scatter_discrete(src, src_channels, dst, dst_channels, frames);
        }
    } else if (dst_channels < src_channels) {
        chmap_fold(src, src_channels, dst, dst_channels, frames);
    } else {
        chmap_scatter_discrete(src, src_channels, dst, dst_channels, frames);
    }
    return AURADSP_OK;
}

auradsp_status auradsp_process_geometry(auradsp_handle h, const float* in,
                                        float* out, int frames,
                                        const auradsp_geometry* expected) {
    if (!expected) return AURADSP_E_PARAM;
    return process_impl(h, in, out, frames, expected);
}

#include "engine_param_table.h"

auradsp_status auradsp_set_param(auradsp_handle h, const char* id,
                                 const void* value, uint32_t bytes) {
    if (!h || !id || !value) return AURADSP_E_PARAM;
    ControlCallGuard guard(h);
    if (!guard.ok()) return AURADSP_E_STATE;
    /* APP1-20 修法二（2026-12-25）：EEL 编译/卸载走
     * lp_compile_mutex -> ctrl_mutex 锁序；编译本身在 ctrl_mutex 外进行，
     * 其它参数路径仍只取 ctrl_mutex。 */
    if (strcmp(id, "liveprog.code") == 0)
        return set_liveprog_code(h, value, bytes);
    if (strcmp(id, "liveprogmc.code") == 0)
        return set_liveprogmc_code(h, value, bytes);
    if (strcmp(id, "liveprog.unload") == 0 ||
        strcmp(id, "liveprogmc.unload") == 0) {
        std::lock_guard<std::mutex> compile_lk(h->lp_compile_mutex);
        std::lock_guard<std::mutex> lk(h->ctrl_mutex);
        drain_latch_reconfigure(h);
        return strcmp(id, "liveprog.unload") == 0
                   ? set_liveprog_unload(h, value, bytes)
                   : set_liveprogmc_unload(h, value, bytes);
    }
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);
    drain_latch_reconfigure(h);

    const EngineParamDesc* desc = find_param_desc(id);
    if (desc) {
        if (desc->custom_set) {
            return desc->custom_set(h, value, bytes);
        }
        if (desc->offset_in_p != kNoOffset) {
            if (bytes < 4) return AURADSP_E_PARAM;
            if (desc->type == ParamType::kBool) {
                const int32_t v = *(const int32_t*)value ? 1 : 0;
                auto* ptr = reinterpret_cast<std::atomic<int32_t>*>(
                    reinterpret_cast<char*>(&h->p) + desc->offset_in_p);
                h->param_same_value_write = ptr->load(std::memory_order_relaxed) == v;
                ptr->store(v);
            } else if (desc->type == ParamType::kInt32) {
                int32_t v = *(const int32_t*)value;
                if (v < (int32_t)desc->min_val) v = (int32_t)desc->min_val;
                if (v > (int32_t)desc->max_val) v = (int32_t)desc->max_val;
                auto* ptr = reinterpret_cast<std::atomic<int32_t>*>(
                    reinterpret_cast<char*>(&h->p) + desc->offset_in_p);
                h->param_same_value_write = ptr->load(std::memory_order_relaxed) == v;
                ptr->store(v);
            } else if (desc->type == ParamType::kFloat) {
                float v = *(const float*)value;
                /* NaN/Inf 必须拒绝：< / > 钳制对 NaN 全为 false，否则会原样
                 * 存入原子量，并沿 powf/反馈结构扩散；链尾卫士只能清输出，
                 * 无法清除已经污染的二阶节/延迟线/FDN 状态。 */
                if (!std::isfinite(v)) {
                    set_error(h, "param: rejected (NaN/Inf input)");
                    return AURADSP_E_PARAM;
                }
                if (v < desc->min_val) v = desc->min_val;
                if (v > desc->max_val) v = desc->max_val;
                auto* ptr = reinterpret_cast<std::atomic<float>*>(
                    reinterpret_cast<char*>(&h->p) + desc->offset_in_p);
                h->param_same_value_write = ptr->load(std::memory_order_relaxed) == v;
                ptr->store(v);
            }
            if (desc->set_hook) {
                desc->set_hook(h);
            }
            return AURADSP_OK;
        }
    }

    return handle_indexed_param_set(h, id, value, bytes);
}

auradsp_status auradsp_get_param(auradsp_handle h, const char* id,
                                 void* out_value, uint32_t bytes) {
    if (!h || !id || !out_value) return AURADSP_E_PARAM;
    ControlCallGuard guard(h);
    if (!guard.ok()) return AURADSP_E_STATE;
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);
    drain_latch_reconfigure(h);

    const EngineParamDesc* desc = find_param_desc(id);
    if (desc) {
        if (desc->custom_get) {
            return desc->custom_get(h, out_value, bytes);
        }
        if (desc->offset_in_p != kNoOffset) {
            if (bytes < 4) return AURADSP_E_PARAM;
            if (desc->type == ParamType::kBool || desc->type == ParamType::kInt32) {
                auto* ptr = reinterpret_cast<const std::atomic<int32_t>*>(
                    reinterpret_cast<const char*>(&h->p) + desc->offset_in_p);
                *(int32_t*)out_value = ptr->load();
                return AURADSP_OK;
            } else if (desc->type == ParamType::kFloat) {
                auto* ptr = reinterpret_cast<const std::atomic<float>*>(
                    reinterpret_cast<const char*>(&h->p) + desc->offset_in_p);
                *(float*)out_value = ptr->load();
                return AURADSP_OK;
            }
        }
    }

    return handle_indexed_param_get(h, id, out_value, bytes);
}

auradsp_state auradsp_get_state(auradsp_handle h) {
    if (!h) return AURADSP_STATE_ERROR;
    ControlCallGuard guard(h);
    if (!guard.ok()) return AURADSP_STATE_ERROR;
    return (auradsp_state)h->state.load();
}

double auradsp_get_latency_ms(auradsp_handle h) {
    if (!h) return 0;
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    /* E-03：jdsp.fs / enableASRC 由控制侧在 ASRC 重配时改写，读侧必须与
     * set_param 同锁才能避免形式上的数据竞争（块长已走原子快照）。 */
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);
    drain_latch_reconfigure(h);
    double ms = 0.0;
    compute_latency(h, &ms);
    return ms;
}

int auradsp_get_component_latency_ms(auradsp_handle h, const char* component,
                                     double* out_ms) {
    if (!h || !component || !out_ms) return -1;
    ControlCallGuard guard(h);
    if (!guard.ok()) return -1;
    std::lock_guard<std::mutex> lk(h->ctrl_mutex);
    drain_latch_reconfigure(h);
    if (!latency_component_known(component)) return -1;
    *out_ms = component_latency_ms(h, component);
    return 0;
}

const char* auradsp_last_error(auradsp_handle h) {
    if (!h) return "null handle";
    ControlCallGuard guard(h);
    if (!guard.ok()) return "engine destroyed";
    /* ENG-08: return a thread-local snapshot taken under the same
     * mutex set_error writes with — the caller can never observe a
     * half-written string, and the pointer stays valid until this
     * thread's next call. */
    thread_local char snapshot[256];
    {
        std::lock_guard<std::mutex> lk(h->last_error_mutex);
        snprintf(snapshot, sizeof(snapshot), "%s", h->last_error);
    }
    return snapshot;
}

uint32_t auradsp_viz_read(auradsp_handle h, auradsp_viz_frame* out, uint32_t max_frames) {
    if (!h || !out || !max_frames) return 0;
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    /* 控制安全入口：宿主的可视化轮询（应用内 10-50ms 一次）顺带消费
     * 粘滞翻转后的重配请求；try_lock 失败留给下一次或 set/get_param。 */
    if (h->latch_reconfig_req.load(std::memory_order_acquire) != 0) {
        std::unique_lock<std::mutex> lk(h->ctrl_mutex, std::try_to_lock);
        if (lk.owns_lock()) drain_latch_reconfigure(h);
    }
    return h->viz.read(out, max_frames);
}

int32_t auradsp_channel_peaks(auradsp_handle h, float* out, int32_t count) {
    if (!h || !out || count <= 0) return 0;
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    /* 门控生效时输出整块被清零，ch_out_peak 停留在门控前的旧值——
     * 直接返回 0（该组本块无贡献），否则桥的跨组合并会把静音期的
     * 陈旧峰值重新点亮成"有声"。 */
    if (h->gate_active.load(std::memory_order_relaxed)) return 0;
    const int ch = h->last_block_ch.load(std::memory_order_relaxed);
    if (ch <= 0) return 0;
    const int n = ch < count ? ch : count;
    for (int c = 0; c < n; ++c)
        out[c] = h->ch_out_peak[c].load(std::memory_order_relaxed);
    return n;
}

uint32_t auradsp_pcm_read(auradsp_handle h, float* out, uint32_t frames) {
    if (!h || !out || !frames) return 0;
    ControlCallGuard guard(h);
    if (!guard.ok() || !h->pcm_hist) return 0;
    const uint64_t total = h->pcm_frames_written.load(std::memory_order_acquire);
    if (total == 0) return 0;
    uint32_t want = frames;
    if ((uint64_t)want > total) want = (uint32_t)total;
    if (want > (uint32_t)kPcmHistFrames) want = (uint32_t)kPcmHistFrames;
    const uint64_t start = total - want;
    for (uint32_t i = 0; i < want; ++i) {
        const size_t slot = (size_t)((start + i) & (uint64_t)(kPcmHistFrames - 1)) * 2;
        out[i * 2]     = h->pcm_hist[slot];
        out[i * 2 + 1] = h->pcm_hist[slot + 1];
    }
    const uint64_t total2 = h->pcm_frames_written.load(std::memory_order_acquire);
    if (total2 - start >= (uint64_t)kPcmHistFrames) return 0;
    return want;
}

} /* extern "C" */
