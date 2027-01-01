/*
 * engine_param_table.h — AuraDSP 参数引擎表驱动分发系统
 *
 * 核心目标：
 *   将 auradsp_set_param 与 auradsp_get_param 中 ~950 行级联 if (!strcmp)
 *   替换为 O(1) 表驱动分发管线，同时 100% 保持既有 C ABI、原子安全性与语义一致。
 */

#pragma once

#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#include <unordered_map>

#include "auradsp_engine.h"
#include "engine_internal.h"
#include "plugins/integration/plugin_chain_adapter.h"
#include "legacy/jdsp/Effects/aura_eel_ram.h"   /* PLT-09：gmem 区表账目 */

enum class ParamType : uint8_t {
    kFloat,
    kInt32,
    kBool
};

using ParamHookFn = void (*)(auradsp_handle h);
using CustomSetFn = auradsp_status (*)(auradsp_handle h, const void* value, uint32_t bytes);
using CustomGetFn = auradsp_status (*)(auradsp_handle h, void* out_value, uint32_t bytes);

inline constexpr size_t kNoOffset = static_cast<size_t>(-1);

struct EngineParamDesc {
    const char* id;
    ParamType   type;
    size_t      offset_in_p;
    float       min_val;
    float       max_val;
    ParamHookFn set_hook;
    CustomSetFn custom_set;
    CustomGetFn custom_get;
};

/* ========================================================================= */
/*                          后置更新钩子 (Set Hooks)                         */
/* ========================================================================= */

/* 2026-12-18（F-03/H-3）：RT 独占状态清理请求。控制线程只置位，RT 块首消费；
 * 避免控制线程直接清 RT 独占状态（P-047/ADR-011 的竞态教训）。 */
static inline void request_rt_state_reset(auradsp_handle h, uint32_t bits) {
    if (h) h->front_state_reset_req.fetch_or(bits, std::memory_order_release);
}

/* 前置效果器别名：F-03 既有调用点保持不变。 */
static inline void request_front_state_reset(auradsp_handle h, uint32_t bits) {
    request_rt_state_reset(h, bits);
}

/* ENG-20（2026-12-21）：同值重写不重置。预设 / 会话回放会整表重写
 * enable / 掩码，值没变也请求 RT 清状态 = 无谓瞬态。通用 setter 在写前
 * 比对现值并置 param_same_value_write（仅控制线程、ctrl_mutex 下）。 */
static inline bool param_written_unchanged(auradsp_handle h) {
    return h && h->param_same_value_write;
}

static void hook_gate_enable(auradsp_handle h) {
    if (param_written_unchanged(h)) return;
    request_front_state_reset(h, kResetFrontGate);
}

static void hook_filter_enable(auradsp_handle h) {
    if (param_written_unchanged(h)) return;
    request_front_state_reset(h, kResetFrontFilter);
}

static void hook_shelf_enable(auradsp_handle h) {
    if (param_written_unchanged(h)) return;
    request_front_state_reset(h, kResetFrontShelf);
}

static void hook_bassmono_enable(auradsp_handle h) {
    /* bassmono 不用清零（会丢低频包络）；沿用 WP4 的一次性首样本初始化，
     * 重开/换对时下一块用首样本贴住，避免 avg-lp 跳变。 */
    if (h && !param_written_unchanged(h))
        h->bm_reinit.store(1, std::memory_order_relaxed);
}

static void hook_deesser_enable(auradsp_handle h) {
    if (param_written_unchanged(h)) return;
    request_front_state_reset(h, kResetFrontDeesser);
}

/* 声道掩码变化：对应节点的历史状态只对旧作用域有效，重选时整节点清零，
 * 避免把被排除声道的陈旧 z1/z2/包络带回来。 */
static void hook_gate_channels(auradsp_handle h) {
    if (param_written_unchanged(h)) return;
    request_front_state_reset(h, kResetFrontGate);
}

static void hook_filter_channels(auradsp_handle h) {
    if (param_written_unchanged(h)) return;
    request_front_state_reset(h, kResetFrontFilter);
}

static void hook_shelf_channels(auradsp_handle h) {
    if (param_written_unchanged(h)) return;
    request_front_state_reset(h, kResetFrontShelf);
}

static void hook_bass_enable(auradsp_handle h) {
    /* bass.enable 同时管 vendor bass 与心理声学低音；重开时清 psycho 状态，
     * 避免复用关闭期间的陈旧干声环/过采样器。 */
    if (!param_written_unchanged(h))
        request_front_state_reset(h, kResetFrontPsycho);
    if (h->open.load()) apply_bass(h);
}

static void hook_bass_gain(auradsp_handle h) {
    if (h->open.load() && h->p.bass_enable.load()) {
        BassBoostSetParam(&h->jdsp, h->p.bass_gain.load());
    }
}

static void hook_bass_mode(auradsp_handle h) {
    const int32_t mode = h->p.bass_mode.load(std::memory_order_relaxed);
    /* ENG-4：同值重发不得重应用配方——mode 之后显式设置的
     * harmonics/blend 会被静默覆写。系统其余回放路径（App 会话/预设
     * 回放、APO 优先槽+依赖重放）口径均为「显式值最终获胜」，引擎
     * 侧在此对齐：配方只在模式真正变化（含首次设置）时生效。 */
    if (mode == h->bass_mode_applied) return;
    h->bass_mode_applied = mode;
    if (mode == 1) {
        h->p.bass_harmonics.store(0.35f, std::memory_order_relaxed);
        h->p.bass_harmonicblend.store(0.5f, std::memory_order_relaxed);
    } else if (mode == 2) {
        h->p.bass_harmonics.store(0.7f, std::memory_order_relaxed);
        h->p.bass_harmonicblend.store(0.7f, std::memory_order_relaxed);
    } else if (mode == 3) {
        // 用户自定义：harmonics/blend 由用户手调，hook 不得覆写。
        // （mode 0=动态增强时显式清零谐波，3=自定义时保留现场值。）
    } else {
        h->p.bass_harmonics.store(0.0f, std::memory_order_relaxed);
    }
}

static void hook_stereo_enable(auradsp_handle h) {
    if (h->open.load()) apply_stereo(h);
}

static void hook_stereo_mix(auradsp_handle h) {
    h->p.stereo_band_used.store(0);
    if (h->open.load()) {
        StereoEnhancementUseUnifiedMix(&h->jdsp);
        apply_stereo(h);
    }
}

static void hook_stereo_band_used(auradsp_handle h) {
    if (h->open.load()) {
        if (h->p.stereo_band_used.load()) {
            apply_stereo(h);
        } else {
            StereoEnhancementUseUnifiedMix(&h->jdsp);
            apply_stereo(h);
        }
    }
}

static void hook_eq_enable(auradsp_handle h) {
    if (h->open.load()) apply_eq(h);
}

static void hook_limiter_enable(auradsp_handle h) {
    h->jdsp.limiterEnabled = h->p.limiter_enable.load();
}

static void hook_post_gain(auradsp_handle h) {
    if (h->open.load()) apply_post(h);
}

static void hook_fx_gains(auradsp_handle h) {
    if (h->open.load()) apply_fx_gains(h);
}

static void hook_reverb_autogain(auradsp_handle h) {
    if (h->open.load()) {
        /* MC FDN 读 h->p.reverb_autogain + h->rev_ag_*（dsp_mc_reverb.cpp）；
         * vendor 路径走 fx 槽 5（P-033 WP1）。两侧都要重置/下推。
         * R-03（2026-12-11）：rev_ag_* 是 RT 每块读改写的平滑量，控制线程
         * 不得直写（P-047 L-02 跨线程写 RT 状态）→ 改发请求，由 RT 消费。 */
        h->rev_ag_reset_req.store(true, std::memory_order_release);
        apply_fx_gains(h);
    }
}

static void hook_gate_autogain(auradsp_handle h) {
    if (h->open.load())
        h->gate_ag_reset_req.store(true, std::memory_order_release);
}

static void hook_dyneq_attack(auradsp_handle h) {
    const float att = h->p.dyneq_attack.load(std::memory_order_relaxed);
    h->p.dyneq_b1_attack.store(att, std::memory_order_relaxed);
    h->p.dyneq_b2_attack.store(att, std::memory_order_relaxed);
    h->p.dyneq_b3_attack.store(att, std::memory_order_relaxed);
}

static void hook_dyneq_release(auradsp_handle h) {
    const float rel = h->p.dyneq_release.load(std::memory_order_relaxed);
    h->p.dyneq_b1_release.store(rel, std::memory_order_relaxed);
    h->p.dyneq_b2_release.store(rel, std::memory_order_relaxed);
    h->p.dyneq_b3_release.store(rel, std::memory_order_relaxed);
}

static void hook_filter_recalc(auradsp_handle h) {
    filter_recalc(h);
}

static void hook_shelf_recalc(auradsp_handle h) {
    shelf_recalc(h);
}

static void hook_liveprog_enable(auradsp_handle h) {
    if (h->open.load()) apply_liveprog(h);
}

static void hook_liveprogmc_enable(auradsp_handle h) {
    if (h->open.load()) apply_liveprogmc(h);
}

static void hook_tube_enable(auradsp_handle h) {
    if (h->open.load()) apply_tube(h);
}

static void hook_tube_gain(auradsp_handle h) {
    if (h->open.load() && h->p.tube_enable.load(std::memory_order_relaxed)) {
        VacuumTubeSetGain(&h->jdsp, (double)h->p.tube_gain.load());
    }
}

static void hook_tube_style(auradsp_handle h) {
    if (h->open.load() && h->p.tube_enable.load(std::memory_order_relaxed)) {
        VacuumTubeSetCharacter(&h->jdsp, (int)h->p.tube_style.load());
    }
}

static void hook_tube_mix(auradsp_handle h) {
    if (h->open.load() && h->p.tube_enable.load(std::memory_order_relaxed)) {
        VacuumTubeSetDryWet(&h->jdsp, h->p.tube_mix.load());
    }
}

static void hook_tube_compensation(auradsp_handle h) {
    if (h->open.load() && h->p.tube_enable.load(std::memory_order_relaxed)) {
        VacuumTubeSetOutComp(&h->jdsp, (double)h->p.tube_compensation.load());
    }
}

static void hook_comp_enable(auradsp_handle h) {
    if (h->open.load()) apply_comp(h);
    compute_latency(h, &h->latency_ms);
}

static void hook_comp_update(auradsp_handle h) {
    if (h->open.load() && h->p.comp_enable.load(std::memory_order_relaxed)) {
        apply_comp(h);
    }
}

static void hook_spatial_enable(auradsp_handle h) {
    /* WP6：统一全模块重置逐通道状态并重算延迟 */
    reset_channel_state(h);
    compute_latency(h, &h->latency_ms);
    /* R-C04-A：空间开关参与双耳折叠判读，折叠状态变化即 comp 消费
     * 路径变化，须重提交使频段表率收敛（同 hook_comp_update 守卫）。 */
    if (h->open.load() && h->p.comp_enable.load(std::memory_order_relaxed)) {
        apply_comp(h);
    }
}

static void hook_spatial_binaural(auradsp_handle h) {
    /* WP6：双耳切换改变输入布局与混响引擎归属，统一全模块重置并重算延迟 */
    reset_channel_state(h);
    compute_latency(h, &h->latency_ms);
    /* R-C04-A：双耳折叠开关直接切换 comp 消费路径（设备率 <-> 工作率），
     * 重提交使频段表率随折叠状态收敛，不等下一次 comp 调参。 */
    if (h->open.load() && h->p.comp_enable.load(std::memory_order_relaxed)) {
        apply_comp(h);
    }
}

/* BUG-S01：spatial.output 自定义 setter（0=auto、1=耳机、2=扬声器）。
 * 越界按参数表惯例钳制；变化时走完整几何请求（新代 + 块边界切换），
 * 由 request_geometry_locked 统一做延迟/重置/comp 重配。 */
static auradsp_status set_spatial_output(auradsp_handle h, const void* value,
                                         uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    int32_t v = *(const int32_t*)value;
    if (v < 0) v = 0;
    if (v > 2) v = 2;
    if (v == h->p.spatial_output.load(std::memory_order_relaxed))
        return AURADSP_OK;
    return request_geometry_locked(
        h, h->pending_channels.load(std::memory_order_relaxed),
        h->pending_mode.load(std::memory_order_relaxed),
        h->p.channels_layout.load(std::memory_order_relaxed), v, nullptr);
}

/* Phase 1：头部俯仰/侧倾（度）与虚拟源距离/空气吸收。均为纯渲染参数，
 * 不改拓扑，无需 reset；DSP 侧按块平滑消费。 */
static auradsp_status set_spatial_headpitch(auradsp_handle h,
                                            const void* value,
                                            uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) return AURADSP_E_PARAM;  // RV18-ENG-02
    if (v < -80.0f) v = -80.0f;
    if (v > 80.0f) v = 80.0f;
    h->p.spatial_headpitch.store(v);
    return AURADSP_OK;
}

static auradsp_status set_spatial_headroll(auradsp_handle h,
                                           const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) return AURADSP_E_PARAM;  // RV18-ENG-02
    if (v < -80.0f) v = -80.0f;
    if (v > 80.0f) v = 80.0f;
    h->p.spatial_headroll.store(v);
    return AURADSP_OK;
}

static auradsp_status set_spatial_distance(auradsp_handle h,
                                           const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) return AURADSP_E_PARAM;  // RV18-ENG-02
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    h->p.spatial_distance.store(v);
    return AURADSP_OK;
}

/* Phase 1c：空间组件的双耳晚期混响送量（独立于混响卡/MC FDN）。 */
static auradsp_status set_spatial_late_send(auradsp_handle h,
                                            const void* value,
                                            uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) return AURADSP_E_PARAM;  // RV18-ENG-02
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    if (v != h->p.spatial_late_send.load(std::memory_order_relaxed)) {
        h->p.spatial_late_send.store(v);
        // 2026-12-18（H-3）：不在控制线程清延迟线（RT 正在读写同一组数据），
        // 改为请求位，由 RT 块首 spatial_late_reset。
        if (v <= 0.0001f) request_rt_state_reset(h, kResetSpatLate);
    }
    return AURADSP_OK;
}

/* Phase 2：是否使用用户导入的 HRIR profile（0=参数化，1=导入）。 */
static auradsp_status set_spatial_hrtf(auradsp_handle h, const void* value,
                                       uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value ? 1 : 0;
    h->p.spatial_hrtf.store(v);
    return AURADSP_OK;
}

/* Phase 3：声像运动（0=无、1=头部跟随、2=3D 环绕）与环绕角速度。 */
static auradsp_status set_spatial_motion(auradsp_handle h, const void* value,
                                         uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    int32_t v = *(const int32_t*)value;
    if (v < 0) v = 0;
    if (v > 2) v = 2;
    if (v != h->p.spatial_motion.load(std::memory_order_relaxed)) {
        h->p.spatial_motion.store(v);
        // 2026-12-18（H-3）：spat_motion_phase 是 RT 独占的读-改-写状态，
        // 控制线程只置请求位，由 RT 块首清零。
        request_rt_state_reset(h, kResetSpatMotion);
    }
    return AURADSP_OK;
}

static auradsp_status set_spatial_motion_speed(auradsp_handle h,
                                               const void* value,
                                               uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) return AURADSP_E_PARAM;  // RV18-ENG-02
    /* 2026-12-18（UI 优化）：允许负有符号角速度 = 反向环绕（逆时针），
     * 供「旋转方向」按钮使用；幅度仍封顶 ±180 °/s。 */
    if (v < -180.0f) v = -180.0f;
    if (v > 180.0f) v = 180.0f;
    h->p.spatial_motion_speed.store(v);
    return AURADSP_OK;
}

static void hook_spatial_custom_param(auradsp_handle h) {
    /* WP7：手动修改 room/width/center 时自动切入自定义风格(3) */
    if (!h->spatial_style_applying) {
        h->p.spatial_style.store(3);
    }
}

static void hook_spatial_style(auradsp_handle h) {
    const int32_t v = h->p.spatial_style.load();
    if (v == 3) {
        // 自定义模式：不覆盖用户手动参数
        return;
    }
    h->spatial_style_applying = true;
    if (v == 0) {  // Dolby 房
        h->p.spatial_room.store(0.7f);
        h->p.spatial_width.store(1.0f);
        h->p.spatial_center.store(0.8f);
    } else if (v == 1) {  // DTS 定位
        h->p.spatial_room.store(0.25f);
        h->p.spatial_width.store(1.1f);
        h->p.spatial_center.store(0.5f);
    } else if (v == 2) {  // 中性
        h->p.spatial_room.store(0.0f);
        h->p.spatial_width.store(1.0f);
        h->p.spatial_center.store(0.5f);
    }
    h->spatial_style_applying = false;
}

static void hook_spatial_autogain(auradsp_handle h) {
    /* R-03（2026-12-11）：spat_ag_* 是 RT 每块读改写的平滑量，控制线程
     * 不得直写（P-047 L-02）→ 改发请求，由 RT 消费复位。 */
    h->spat_ag_reset_req.store(true, std::memory_order_release);
}

static void hook_crossfeed_enable(auradsp_handle h) {
    if (h->open.load()) apply_crossfeed(h);
    compute_latency(h, &h->latency_ms);
}

static void hook_crossfeed_mode(auradsp_handle h) {
    const int mode = h->p.xfeed_mode.load(std::memory_order_relaxed);
    if (mode == 0) {
        h->p.xfeed_fcut.store(700.0f, std::memory_order_relaxed);
        h->p.xfeed_feed.store(4.5f, std::memory_order_relaxed);
    } else if (mode == 1) {
        h->p.xfeed_fcut.store(700.0f, std::memory_order_relaxed);
        h->p.xfeed_feed.store(6.0f, std::memory_order_relaxed);
    } else if (mode == 2) {
        h->p.xfeed_fcut.store(650.0f, std::memory_order_relaxed);
        h->p.xfeed_feed.store(9.5f, std::memory_order_relaxed);
    }
    if (h->open.load() && h->p.xfeed_enable.load()) apply_crossfeed(h);
}

static void hook_crossfeed_custom(auradsp_handle h) {
    if (h->open.load() && h->p.xfeed_enable.load() && h->p.xfeed_mode.load() == 3) {
        apply_crossfeed(h);
    }
}

/* [PATCHED-AuraDSP P-033] 自定义混响参数变更钩子：preset==-2 时触发重建 */
static void hook_reverb_custom(auradsp_handle h) {
    if (h->open.load() && h->p.reverb_preset.load(std::memory_order_relaxed) == -2) {
        apply_reverb(h);
    }
}

/* ========================================================================= */
/*                   自定义 Set / Get 逻辑 (Custom Handlers)                  */
/* ========================================================================= */

static auradsp_status set_bass_intensity(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float intensity = *(const float*)value;
    /* NaN/Inf 必须拒绝：< / > 钳制对 NaN 恒 false，会直接污染谐波增益与
     * vendor 二阶节状态（链尾卫士只能清输出，清不掉状态）。 */
    if (!std::isfinite(intensity)) {
        set_error(h, "bass.intensity: rejected (NaN/Inf input)");
        return AURADSP_E_PARAM;
    }
    if (intensity < 0.0f) intensity = 0.0f;
    if (intensity > 1.0f) intensity = 1.0f;
    float gain = intensity * 15.0f;
    h->p.bass_gain.store(gain);
    if (h->open.load() && h->p.bass_enable.load()) {
        BassBoostSetParam(&h->jdsp, gain);
    }
    return AURADSP_OK;
}

static auradsp_status get_bass_intensity(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float gain = h->p.bass_gain.load();
    float intensity = gain / 15.0f;
    if (intensity < 0.0f) intensity = 0.0f;
    if (intensity > 1.0f) intensity = 1.0f;
    *(float*)out_value = intensity;
    return AURADSP_OK;
}

static auradsp_status set_reverb_preset(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    /* 18 = SF_REVERB_PRESET_LONGREVERB2（sf_presetreverb 最高分支）。
     * 越界会落到 switch default，comb/delay size 保持 0，下一音频块
     * (pos+1)%N 整数模零 → SIGFPE；VM/AIDL/预设恢复均可触达。 */
    if (v < -2 || v > 18) return AURADSP_E_PARAM;
    if (v != h->p.reverb_preset.load(std::memory_order_relaxed)) {
        h->p.reverb_preset.store(v);
        /* WP1：切换预设/开关时清 MC FDN 尾音（RT 侧 5ms 淡出后清状态）。 */
        mc_reverb_reset(h);
    }
    if (h->open.load()) apply_reverb(h);
    compute_latency(h, &h->latency_ms);
    return AURADSP_OK;
}

/* WP1：freeverb.enable 退役，保留为 reverb.preset 的 deprecated 写别名。
 * 写 1 → 若当前关闭则恢复默认预设 0；写 0 → 关闭（-1）。 */
static auradsp_status set_freeverb_enable_alias(auradsp_handle h, const void* value,
                                                uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t on = *(const int32_t*)value ? 1 : 0;
    h->p.fv_enable.store(on);
    const int32_t rv = h->p.reverb_preset.load(std::memory_order_relaxed);
    if (on) {
        if (rv == -1) {
            h->p.reverb_preset.store(0);
            mc_reverb_reset(h);
        }
    } else if (rv != -1) {
        h->p.reverb_preset.store(-1);
        mc_reverb_reset(h);
    }
    if (h->open.load()) apply_reverb(h);
    compute_latency(h, &h->latency_ms);
    return AURADSP_OK;
}

/* WP1：spatial.fdn 已移除（MC 混响接管离散多声道晚期混响）。
 * 保留 deprecated 写别名：写 1 且混响关闭时打开默认预设 5（LARGEHALL1）。 */
static auradsp_status set_spatial_fdn_alias(auradsp_handle h, const void* value,
                                            uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t on = *(const int32_t*)value ? 1 : 0;
    h->p.spatial_fdn.store(on);
    if (on && h->p.reverb_preset.load(std::memory_order_relaxed) == -1) {
        h->p.reverb_preset.store(5);
        mc_reverb_reset(h);
        if (h->open.load()) apply_reverb(h);
        compute_latency(h, &h->latency_ms);
    }
    return AURADSP_OK;
}

/* WP1：spatial.late 已移除。旧会话迁移：仅当 freeverb.wet 仍为默认 0.35
 * 时把 late 写进 freeverb.wet，避免覆盖用户已调过的干湿比。 */
static auradsp_status set_spatial_late_alias(auradsp_handle h, const void* value,
                                             uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) {
        set_error(h, "param: rejected (NaN/Inf input)");
        return AURADSP_E_PARAM;
    }
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    h->p.spatial_late.store(v);
    if (h->p.fv_wet.load(std::memory_order_relaxed) == 0.35f) {
        h->p.fv_wet.store(v);
    }
    return AURADSP_OK;
}

static auradsp_status set_convolver_enable(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value ? 1 : 0;
    h->p.conv_enable.store(v);
    if (h->open.load()) {
        /* T2（2026-12-17，owner 裁定 A）：convolverEnabled 由 RT 在 stage_conv
         * （lock=1）内读取，控制侧写必须同持 jdsp_lock（AGENT.md §3.1.2）。
         * apply_convolver 内部不再加锁：create 的 apply_params_locked 路径
         * 无需锁，且 jdsp_lock 非递归。 */
        jdsp_lock(&h->jdsp);
        apply_convolver(h);
        jdsp_unlock(&h->jdsp);
    }
    compute_latency(h, &h->latency_ms);
    return AURADSP_OK;
}

static auradsp_status set_convolver_mix(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) { set_error(h, "convolver.mix: rejected (NaN/Inf input)"); return AURADSP_E_PARAM; }
    if (v < 0.0f) v = 0.0f; if (v > 1.0f) v = 1.0f;
    h->p.conv_mix.store(v);
    /* T2：mix 三字段由 RT stage_conv 读取（lock=1），写入同持 jdsp_lock。 */
    jdsp_lock(&h->jdsp);
    h->jdsp.auraConvWet = v;
    h->jdsp.auraConvDry = 1.0f - v;
    h->jdsp.auraConvMixUsed = (v < 0.999f) ? 1 : 0;
    jdsp_unlock(&h->jdsp);
    return AURADSP_OK;
}

static void clear_convolver_loaded(auradsp_handle h) {
    /* [PATCHED-AuraDSP P-032] 清除 IR **不再强制关闭 conv_enable**：
     * 用户要求"无文件就回到未加载态、效果内部直通"，开关由用户自己管。
     * apply_convolver 在 conv_enable=1 且 ir_ready=false 时走
     * Convolver1DDisable（直通），语义已正确。 */
    h->ir_ready.store(false);
    h->ir_frames.store(0);
    h->ir_channels.store(0);
    h->ir_src_rate.store(0);
    h->ir_peak.store(0.0f);
    memset(h->ir_spectrum, 0, sizeof(h->ir_spectrum));
    if (h->open.load()) {
        /* T2：同 set_convolver_enable，apply 前后持锁。 */
        jdsp_lock(&h->jdsp);
        apply_convolver(h);
        jdsp_unlock(&h->jdsp);
    }
}

static auradsp_status set_convolver_ir_path(auradsp_handle h, const void* value, uint32_t bytes) {
    if (!h->open.load()) { set_error(h, "convolver.ir.path: engine closed"); return AURADSP_E_STATE; }
    // APO empty-string publication is an explicit unload, not a malformed file.
    if (bytes == 0 || (value && bytes == 1 && *(const char*)value == '\0')) {
        clear_convolver_loaded(h);
        compute_latency(h, &h->latency_ms);
        return AURADSP_OK;
    }
    if (!value || bytes > 4096) {
        clear_convolver_loaded(h);
        compute_latency(h, &h->latency_ms);
        set_error(h, "convolver.ir.path: invalid length");
        return AURADSP_E_PARAM;
    }
    char* pbuf = (char*)conv_path_alloc((size_t)bytes + 1);
    if (!pbuf) {
        /* R-E02：分配失败不卸载旧 IR（见下方失败分支口径）。 */
        set_error(h, "convolver.ir.path: out of memory");
        return AURADSP_E_IO;
    }
    memcpy(pbuf, value, bytes);
    pbuf[bytes] = 0;
    const auradsp_status st = load_ir_file(h, pbuf);
    free(pbuf);
    if (st != AURADSP_OK) {
        /* 失败处置分口径（R-E02，2026-12-01）：
         * - 分配失败（load_ir_file 以 ir_load_failed_oom 标明的
         *   OOM，含 vendor 存储副本的 -2 通道）：旧 IR 未被触碰，
         *   **保留**——输出连续，用户可重试；
         * - vendor 重建期失败（P-089 的 -3）：旧卷积器已被销毁，
         *   load_ir_file 返回 E_STATE 并已清零，这里再清无害；
         * - 其余失败（解析/门卫 E_PARAM、打不开等普通 E_IO、
         *   vendor 触碰后失败 E_STATE）：沿用既有诚实口径卸载
         *   （E_STATE 时 load_ir_file 已清零，这里再清无害）。 */
        if (st == AURADSP_E_IO && h->ir_load_failed_oom) return st;
        clear_convolver_loaded(h);
        compute_latency(h, &h->latency_ms);
        return st;
    }
    if (h->p.conv_enable.load(std::memory_order_relaxed) && h->open.load()) {
        /* T2：IR 装载完成后仅改 enable 标志，短持锁；load_ir_file/vendor 自锁
         * 已在调用前结束，避免非递归锁重入。 */
        jdsp_lock(&h->jdsp);
        apply_convolver(h);
        jdsp_unlock(&h->jdsp);
    }
    compute_latency(h, &h->latency_ms);
    return AURADSP_OK;
}

static auradsp_status set_convolver_clear(auradsp_handle h, const void* /*value*/, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    clear_convolver_loaded(h);
    compute_latency(h, &h->latency_ms);
    return AURADSP_OK;
}

static auradsp_status get_convolver_ready(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->ir_ready.load() ? 1 : 0;
    return AURADSP_OK;
}

static auradsp_status get_convolver_ir_frames(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->ir_frames.load();
    return AURADSP_OK;
}

static auradsp_status get_convolver_ir_channels(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->ir_channels.load();
    return AURADSP_OK;
}

static auradsp_status get_convolver_ir_src_rate(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->ir_src_rate.load();
    return AURADSP_OK;
}

static auradsp_status get_convolver_ir_peak(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(float*)out_value = h->ir_peak.load();
    return AURADSP_OK;
}

static auradsp_status get_convolver_ir_spectrum(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (!h->ir_ready.load()) return AURADSP_E_STATE;
    const int ch = h->ir_channels.load();
    if (ch <= 0 || ch > 8) return AURADSP_E_STATE;
    const size_t req = (size_t)ch * AURADSP_VIZ_BANDS * sizeof(float);
    if (bytes < req) {
        set_error(h, "convolver.ir.spectrum: buffer too small");
        return AURADSP_E_PARAM;
    }
    memcpy(out_value, h->ir_spectrum, req);
    return AURADSP_OK;
}

static auradsp_status set_arbmag_enable(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value ? 1 : 0;
    h->p.arbmag_enable.store(v);
    if (h->open.load()) apply_arbmag(h);
    compute_latency(h, &h->latency_ms);
    return AURADSP_OK;
}

/* vendor 的 strtof/get_floatArb 会接受 nan/inf（errno 不报），随后
 * gainAtLogGrid/NodesSorter 会把非有限值带进 FIR/卷积状态。legacy 只读，
 * 因此在入口按“可解析数字必须是有限值”逐 token 拒绝。 */
static bool arbmag_numeric_finite(const char* s) {
    if (!s) return false;
    for (const char* p = s; *p;) {
        const char c = *p;
        const bool maybeNum = (c >= '0' && c <= '9') || c == '+' || c == '-' ||
                              c == '.' || c == 'n' || c == 'N' ||
                              c == 'i' || c == 'I';
        if (maybeNum) {
            char* end = nullptr;
            const double v = strtod(p, &end);
            if (end != p) {
                if (!std::isfinite(v)) return false;
                p = end;
                continue;
            }
        }
        ++p;
    }
    return true;
}

/* [PATCHED-AuraDSP P-048] L-03：arbMag 主卷积的刷新必须与 RT 的 Process 互斥。
 *
 * 实况：vendor 的 ArbitraryResponseEqualizerStringParser 会对 arbMag.conv 做
 * 原位 RefreshImpulseResponse（改写 _segmentsLL/RRIRRe/Im 与 _current/_overlap），
 * 而 RT 的 stage_arbmag 正在同一对象上跑 FFTConvolver2x2Process ⇒ 数据竞争
 * （IR 段指针与 _current 被边处理边改写）。同族的 Enable(forceRefresh) 路径
 * 更重：它对 arbMag.conv 做 Free + Load（释放后使用 ⇒ UAF，崩溃级）。
 *
 * 修法：kAuraStages 的 arbmag stage 置 lock=1（RT 取 jdsp_lock），控制侧
 * 刷新前同持 jdsp_lock —— 符合仓库既有约定「控制侧结构变更路径必须同持
 * jdsp_lock」。Enable(forceRefresh) 路径本身已在 vendor 内部持锁，无需改。
 * 代价：刷新期间 RT 在 arbmag stage 上阻塞一次（亚毫秒级，远小于 comp 的
 * 全量重算，不产生可闻卡顿）。
 */
static void arbmag_refresh_vendor_conv(auradsp_handle h, char* curve) {
    jdsp_lock(&h->jdsp);
    ArbitraryResponseEqualizerStringParser(&h->jdsp, curve);
    jdsp_unlock(&h->jdsp);
}

static auradsp_status set_arbmag_string(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes == 0 || (bytes == 1 && ((const char*)value)[0] == 0)) {
        // 清空曲线：先停用 vendor 路径（否则 RT 仍用上一份 IR 卷积），
        // 再按 legacy 自己的释放路径回收节点（直接写 nodesCount=0 会漏掉
        // 每个 EqNode 的 free，进程生命周期内不回收）。
        free(h->arbmag_string);
        h->arbmag_string = nullptr;
        h->arbmag_string_len = 0;
        h->p.arbmag_nodes.store(0);
        h->p.arbmag_ready.store(0);
        ArbitraryResponseEqualizerDisable(&h->jdsp);
        EqNodesFree(&h->jdsp.arbMag.instance.coeffGen);
        // 逐声道池发布「未装载」活动槽，走 RT 直通分支（不再加载零 IR）
        // [PATCHED-AuraDSP P-047] 双槽化后不能直写活动槽的 loaded（与 RT 读竞争）。
        arbmag_pool_disable(h);
        return AURADSP_OK;
    }
    if (bytes > 256 * 1024) {
        set_error(h, "arbmag.string: invalid length (max 256KiB)");
        return AURADSP_E_PARAM;
    }
    /* 先分配副本再提交（2026-10-31 审查修复）：旧实现先让 vendor 生效、
     * 后分配持久副本，OOM 时返回 E_IO 但引擎状态已变，get_param 回读与
     * 实际状态打架。现在副本分配失败时状态完全不变。 */
    char* arbmag_new = (char*)malloc((size_t)bytes + 1);
    if (!arbmag_new) { set_error(h, "arbmag.string: out of memory"); return AURADSP_E_IO; }
    memcpy(arbmag_new, value, bytes);
    arbmag_new[bytes] = 0;
    if (!arbmag_numeric_finite(arbmag_new)) {
        free(arbmag_new);
        set_error(h, "arbmag.string: parse failed (non-finite numeric token)");
        return AURADSP_E_PARAM;
    }
    /* [PATCHED-AuraDSP P-048] L-03：刷新主卷积须与 RT 互斥（同持 jdsp_lock）。 */
    arbmag_refresh_vendor_conv(h, arbmag_new);
    const int nodes = (int)h->jdsp.arbMag.instance.coeffGen.nodesCount;
    /* B 轮复查：畸形输入（如 "20:6.0" 无 GraphicEQ 前缀）会被 legacy 解析器
     * 产出垃圾 nodesCount，apply_arbmag 随之越界读 → 引擎 AV（实测读 0xFF..FF）。
     * 护栏：nodes 合理性校验 + 失败时恢复上次合法曲线（或标记未就绪），
     * 绝不让部分损坏的 coeffGen 进入后续 process。 */
    if (nodes < 2 || nodes > 65536) {
        if (h->arbmag_string && h->arbmag_string_len) {
            /* [PATCHED-AuraDSP P-048] 同上：回滚到上一份合法曲线也要与 RT 互斥。 */
            arbmag_refresh_vendor_conv(h, h->arbmag_string);
        } else {
            h->jdsp.arbMag.instance.coeffGen.nodesCount = 0;
        }
        free(arbmag_new);
        set_error(h, "arbmag.string: parse failed (invalid curve)");
        h->p.arbmag_nodes.store(0);
        h->p.arbmag_ready.store(0);
        return AURADSP_E_PARAM;
    }
    h->p.arbmag_nodes.store(nodes);
    h->p.arbmag_ready.store(nodes > 0 ? 1 : 0);
    if (h->open.load() && h->p.arbmag_enable.load(std::memory_order_relaxed)) {
        apply_arbmag(h);
    } else {
        /* B5 后续：即使尚未 enable/open（曲线先生效），也把逐声道池同步到
         * 新 IR——多声道链按 mask 位决定是否进池，进池前池必须已装载。 */
        arbmag_pool_reload(h);
    }
    free(h->arbmag_string);
    h->arbmag_string = arbmag_new;
    h->arbmag_string_len = (size_t)bytes;
    return AURADSP_OK;
}

static auradsp_status get_arbmag_string(auradsp_handle h, void* out_value, uint32_t bytes) {
    /* S-10 修复：无副本分支也写 1 字节终末符，bytes<1 即理论越写。 */
    if (bytes < 1) return AURADSP_E_PARAM;
    if (!h->arbmag_string) { *(char*)out_value = 0; return AURADSP_OK; }
    if (bytes < h->arbmag_string_len + 1) { set_error(h, "arbmag.string: buffer too small"); return AURADSP_E_PARAM; }
    memcpy(out_value, h->arbmag_string, h->arbmag_string_len + 1);
    return AURADSP_OK;
}

static auradsp_status get_arbmag_ready(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->p.arbmag_ready.load();
    return AURADSP_OK;
}

static auradsp_status get_arbmag_node_count(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->p.arbmag_nodes.load();
    return AURADSP_OK;
}

static auradsp_status set_ddc_load(auradsp_handle h, const void* value, uint32_t bytes) {
    if (!h->open.load()) { set_error(h, "ddc.load: engine closed"); return AURADSP_E_STATE; }
    if (bytes == 0 || (value && bytes == 1 && *(const char*)value == '\0')) {
        DDCClear(&h->jdsp);
        h->p.ddc_ready.store(0);
        compute_latency(h, &h->latency_ms);
        return AURADSP_OK;
    }
    if (!value || bytes > 4096) {
        DDCClear(&h->jdsp);
        h->p.ddc_ready.store(0);
        compute_latency(h, &h->latency_ms);
        set_error(h, "ddc.load: invalid path (length)");
        return AURADSP_E_PARAM;
    }
    char* pbuf = (char*)malloc((size_t)bytes + 1);
    if (!pbuf) {
        DDCClear(&h->jdsp);
        h->p.ddc_ready.store(0);
        compute_latency(h, &h->latency_ms);
        set_error(h, "ddc.load: out of memory");
        return AURADSP_E_IO;
    }
    memcpy(pbuf, value, bytes);
    pbuf[bytes] = 0;
    auradsp_status st = AURADSP_OK;
    /* V-04（2026-11-20 复核）：DDC 上限与 FileGate 统一——原写死 4MiB 与
     * gate.maxFileMb 不一致（卷积器等路径均按 gate）。read_text_file 的
     * max_bytes 是 long，钳到 2GiB-1 防 32 位 long 平台溢出。 */
    const long long gateBytes = gate_file_bytes(h);
    const long maxBytes = gateBytes > 2147483647LL ? 2147483647L : (long)gateBytes;
    char* content = read_text_file(h, pbuf, maxBytes, &st);
    free(pbuf);
    if (!content) {
        DDCClear(&h->jdsp);
        h->p.ddc_ready.store(0);
        compute_latency(h, &h->latency_ms);
        return st;
    }
    const int rc = DDCStringParser(&h->jdsp, content);
    free(content);
    if (rc < 0) {
        // DDCStringParser historically retained the old active view on parse
        // failure. H10 requires failure to unload, not merely clear a flag.
        DDCClear(&h->jdsp);
        h->p.ddc_ready.store(0);
        compute_latency(h, &h->latency_ms);
        if (rc == -4)
            set_error(h, "ddc.load: engine busy (no free ddc slot, retryable)");
        else
            set_error(h, "ddc.load: parse failed (need SR_44100/SR_48000 coeffs)");
        return AURADSP_E_PARAM;
    }
    h->p.ddc_ready.store(1);
    if (h->open.load() && h->p.ddc_enable.load(std::memory_order_relaxed)) {
        /* [PATCHED-AuraDSP P-017 B1-b] DDCStringParser/DDCEnable 已无需外部
         * jdsp_lock：RT 块首读一次 ddcActive 快照（stage_ddc lock=0），
         * 解析与换指针全程在控制线程（ctrl_mutex 串行化并发控制调用）。 */
        DDCEnable(&h->jdsp, 1);
    }
    compute_latency(h, &h->latency_ms);
    return AURADSP_OK;
}

static auradsp_status set_ddc_enable(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value ? 1 : 0;
    h->p.ddc_enable.store(v);
    /* [PATCHED-AuraDSP P-017 B1-b] Z14 的 jdsp_lock 互斥已由影子视图取代：
     * kAuraStages ddc lock=0，RT 块首读一次 ddcActive 快照；DDCEnable
     * 的 ddcForceRefresh 重解析路径（DDCRefresh 构建新 SOS 数组 + 原子
     * 换指针 + 在途守卫后释放旧数组）不再与 RT 的字段级读取竞争。
     * ddcEnabled 为明文 int（x86 对齐写即原子），与 Z13 comp 开关同级。 */
    if (v && h->p.ddc_ready.load(std::memory_order_relaxed)) {
        const int rc = DDCEnable(&h->jdsp, 1);
        if (rc != 1) {
            h->p.ddc_enable.store(0);
            set_error(h, rc == -4 ? "ddc.enable: engine busy (retryable)"
                                  : "ddc.enable: rejected");
            return AURADSP_E_STATE;
        }
    } else {
        DDCDisable(&h->jdsp);
    }
    return AURADSP_OK;
}

static auradsp_status get_ddc_ready(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->p.ddc_ready.load();
    return AURADSP_OK;
}

static auradsp_status set_channels_mode(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v != 0 && v != 1) {
        set_error(h, "channels.mode: out of range (0=matrix, 1=discrete)");
        return AURADSP_E_PARAM;
    }
    return request_geometry_locked(
        h, h->pending_channels.load(std::memory_order_relaxed), v,
        h->p.channels_layout.load(std::memory_order_relaxed),
        h->p.spatial_output.load(std::memory_order_relaxed), nullptr);
}

static auradsp_status set_channels_count(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v != 2 && v != 4 && v != 6 && v != 8) {
        set_error(h, "channels.count: out of range (2/4/6/8 only)");
        return AURADSP_E_PARAM;
    }
    return request_geometry_locked(
        h, v, h->pending_mode.load(std::memory_order_relaxed),
        h->p.channels_layout.load(std::memory_order_relaxed),
        h->p.spatial_output.load(std::memory_order_relaxed), nullptr);
}

static auradsp_status get_channels_mode(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->pending_mode.load(std::memory_order_relaxed);
    return AURADSP_OK;
}

static auradsp_status get_channels_count(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->pending_channels.load(std::memory_order_relaxed);
    return AURADSP_OK;
}

/* [RV18-ENG-24 2026-12-25] 5.1.2 已移除：引擎层只接受 legacy 7.1（0），
 * 任何非 0 值（含旧会话/宿主残留的 1）一律拒绝，不再提供 5.1.2 入口。 */
static auradsp_status set_channels_layout(auradsp_handle h, const void* value,
                                          uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v != 0) {
        set_error(h, "channels.layout: unsupported (5.1.2 removed; only 0=legacy)");
        return AURADSP_E_PARAM;
    }
    if (v == h->p.channels_layout.load(std::memory_order_relaxed))
        return AURADSP_OK;
    return request_geometry_locked(
        h, h->pending_channels.load(std::memory_order_relaxed),
        h->pending_mode.load(std::memory_order_relaxed), v,
        h->p.spatial_output.load(std::memory_order_relaxed), nullptr);
}

/* ---- WP0 脚手架（多声道重构 2026-10-25）------------------------------
 * 以下参数本阶段只做存取与越界拒绝，默认值保持旧行为；消费点：
 *   bassmono.pairs/merge → WP4；comp.mode → WP3；
 *   reverb.engine → 只读诊断（路径判定 reverb_path_kind，WP1 共用）。 */
static auradsp_status set_bassmono_pairs(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v < 0 || v > 0x0F) {
        set_error(h, "bassmono.pairs: out of range (0..15)");
        return AURADSP_E_PARAM;
    }
    if (v != h->p.bassmono_pairs.load(std::memory_order_relaxed)) {
        h->p.bassmono_pairs.store(v);
        h->bm_reinit.store(1, std::memory_order_relaxed);
    }
    return AURADSP_OK;
}

/* 2026-12-18：deesser 独立声道掩码。越界拒绝（不静默钳位），变化时请求
 * RT 清 deesser 状态，避免把被排除声道的旧包络带回来。 */
static auradsp_status set_deesser_channels(auradsp_handle h, const void* value,
                                           uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v < 0 || v > 255) {
        set_error(h, "deesser.channels: out of range (0..255)");
        return AURADSP_E_PARAM;
    }
    if (v != h->p.deesser_channels.load(std::memory_order_relaxed)) {
        h->p.deesser_channels.store(v);
        request_front_state_reset(h, kResetFrontDeesser);
    }
    return AURADSP_OK;
}

static auradsp_status set_bassmono_merge(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v != 0 && v != 1) {
        set_error(h, "bassmono.merge: out of range (0/1 only)");
        return AURADSP_E_PARAM;
    }
    if (v != h->p.bassmono_merge.load(std::memory_order_relaxed)) {
        h->p.bassmono_merge.store(v);
        h->bm_reinit.store(1, std::memory_order_relaxed);
    }
    return AURADSP_OK;
}

static auradsp_status set_comp_mode(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v != 0 && v != 1) {
        set_error(h, "comp.mode: out of range (0=per-channel, 1=per-pair)");
        return AURADSP_E_PARAM;
    }
    /* [RV22 A-09] 同值重写不强制全量重建（与 enable/掩码口径一致）。 */
    if (v == h->p.comp_mode.load(std::memory_order_relaxed)) return AURADSP_OK;
    h->p.comp_mode.store(v);
    if (h->open.load() && h->p.comp_enable.load(std::memory_order_relaxed)) {
        h->jdsp.compForceRefresh = 1;
        apply_comp(h);
    }
    return AURADSP_OK;
}

static void hook_comp_channels(auradsp_handle h) {
    if (param_written_unchanged(h)) return; /* [RV22 A-09] */
    if (h && h->open.load() && h->p.comp_enable.load(std::memory_order_relaxed)) {
        h->jdsp.compForceRefresh = 1;
        apply_comp(h);
    }
}

/* ASIO/参数块容量：MB 开启时 56 条 comp.band* 会挤爆字符串载荷。
 * 用单条 comp.bandpack=thr,ratio,knee,attack,release,enable,solo,mute,...
 * 传输（7 段 × 8 字段）；APO/UI 仍走标准参数，pack 只作为 ASIO 紧凑通道。 */
static auradsp_status set_comp_bandpack(auradsp_handle h, const void* value,
                                        uint32_t bytes) {
    if (!value || bytes == 0) {
        set_error(h, "comp.bandpack: invalid length (empty)");
        return AURADSP_E_PARAM;
    }
    /* RV18-ENG-03：有界拷贝补 NUL 再解析，strtod 不得越过 bytes 边界；
     * 内嵌 NUL 之后有非零垃圾同样拒绝。56 值最长约 1.5KB，8KB 封顶。 */
    if (bytes > 8192) {
        set_error(h, "comp.bandpack: invalid length (too long)");
        return AURADSP_E_PARAM;
    }
    char buf[8193];
    memcpy(buf, value, bytes);
    buf[bytes] = '\0';
    const size_t eff = strlen(buf);
    for (size_t i = eff + 1; i < bytes; ++i) {
        if (buf[i] != '\0') {
            set_error(h, "comp.bandpack: invalid encoding (trailing data)");
            return AURADSP_E_PARAM;
        }
    }
    const char* p = buf;
    const char* end = buf + eff;
    float vals[56];
    int n = 0;
    while (n < 56) {
        while (p < end && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) ++p;
        if (p >= end) break;
        char* q = nullptr;
        const double v = std::strtod(p, &q);
        if (q == p || !std::isfinite(v)) {
            set_error(h, "comp.bandpack: invalid encoding (malformed value)");
            return AURADSP_E_PARAM;
        }
        vals[n++] = (float)v;
        p = q;
        if (n < 56) {
            while (p < end && (*p == ' ' || *p == '\t')) ++p;
            if (p >= end || *p != ',') {
                set_error(h, "comp.bandpack: invalid length (expected comma)");
                return AURADSP_E_PARAM;
            }
            ++p;
        }
    }
    while (p < end && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) ++p;
    if (n != 56 || (p < end && *p != '\0')) {
        set_error(h, "comp.bandpack: invalid length (expected 56 values)");
        return AURADSP_E_PARAM;
    }
    for (int i = 0; i < 56; ++i) {
        const int b = i / 8, f = i % 8;
        if (f == 0) h->p.comp_band_thr[b].store(vals[i] < -48.0f ? -48.0f :
                                             (vals[i] > 0.0f ? 0.0f : vals[i]));
        else if (f == 1) h->p.comp_band_ratio[b].store(vals[i] < 1.0f ? 1.0f :
                                               (vals[i] > 20.0f ? 20.0f : vals[i]));
        else if (f == 2) h->p.comp_band_knee[b].store(vals[i] < 0.0f ? 0.0f :
                                               (vals[i] > 18.0f ? 18.0f : vals[i]));
        else if (f == 3) h->p.comp_band_attack[b].store(vals[i] < 0.001f ? 0.001f :
                                                (vals[i] > 0.5f ? 0.5f : vals[i]));
        else if (f == 4) h->p.comp_band_release[b].store(vals[i] < 0.02f ? 0.02f :
                                                 (vals[i] > 0.5f ? 0.5f : vals[i]));
        else if (f == 5) h->p.comp_band_enable[b].store(vals[i] != 0.0f ? 1 : 0);
        else if (f == 6) h->p.comp_band_solo[b].store(vals[i] != 0.0f ? 1 : 0);
        else h->p.comp_band_mute[b].store(vals[i] != 0.0f ? 1 : 0);
    }
    apply_comp(h);
    return AURADSP_OK;
}

static auradsp_status set_reverb_engine_readonly(auradsp_handle h, const void*, uint32_t) {
    set_error(h, "reverb.engine: read-only");
    return AURADSP_E_PARAM;
}

static auradsp_status get_reverb_engine(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t rv = h->p.reverb_preset.load(std::memory_order_relaxed);
    *(int32_t*)out_value = (rv == -1) ? -1 : reverb_path_kind(h);
    return AURADSP_OK;
}

static auradsp_status set_gate_max_ir_seconds(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) { set_error(h, "gate.maxIrSeconds: rejected (NaN/Inf input)"); return AURADSP_E_PARAM; }
    if (v < 0.1f) v = 0.1f;
    if (v > 600.0f) v = 600.0f;
    h->gate_max_ir_seconds.store(v);
    return AURADSP_OK;
}

static auradsp_status get_gate_max_ir_seconds(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(float*)out_value = h->gate_max_ir_seconds.load();
    return AURADSP_OK;
}

static auradsp_status set_gate_max_file_mb(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    float v = *(const float*)value;
    if (!std::isfinite(v)) { set_error(h, "gate.maxFileMb: rejected (NaN/Inf input)"); return AURADSP_E_PARAM; }
    if (v < 1.0f) v = 1.0f;
    if (v > 4096.0f) v = 4096.0f;
    h->gate_max_file_mb.store(v);
    return AURADSP_OK;
}

static auradsp_status get_gate_max_file_mb(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(float*)out_value = h->gate_max_file_mb.load();
    return AURADSP_OK;
}

static auradsp_status set_viz_fft_size(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    const int32_t v = *(const int32_t*)value;
    if (v < 1024 || v > kVizFftMax || (v & (v - 1)) != 0) {
        set_error(h, "viz.fftSize: out of range (power of two within [1024, 8192])");
        return AURADSP_E_PARAM;
    }
    if (h->viz_emitted.load(std::memory_order_relaxed)) {
        set_error(h, "viz.fftSize: rejected (only changeable before the first viz frame)");
        return AURADSP_E_STATE;
    }
    rebuild_hann(h, (int)v);
    h->viz_fft_size.store((int)v);
    return AURADSP_OK;
}

static auradsp_status get_viz_fft_size(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->viz_fft_size.load();
    return AURADSP_OK;
}

static auradsp_status set_mode_latency(auradsp_handle h, const void* /*value*/, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    set_error(h, "mode.latency: unsupported (removed by ADR-006, latency is measurement-only)");
    return AURADSP_E_PARAM;
}

static auradsp_status get_mode_latency(auradsp_handle /*h*/, void* /*out_value*/, uint32_t /*bytes*/) {
    return AURADSP_E_PARAM;
}

static auradsp_status set_eq_curve(auradsp_handle h, const void* value, uint32_t bytes) {
    if (!h->open.load()) { set_error(h, "eq.curve: engine closed"); return AURADSP_E_STATE; }
    if (bytes == 0 || bytes > 4096) {
        set_error(h, "eq.curve: invalid length");
        return AURADSP_E_PARAM;
    }
    char* txt = (char*)malloc((size_t)bytes + 1);
    if (!txt) { set_error(h, "eq.curve: out of memory"); return AURADSP_E_IO; }
    memcpy(txt, value, bytes);
    txt[bytes] = 0;
    double freqAx[NUMPTS], gainAx[NUMPTS];
    int interp = 1, op = 0;
    /* S-5：EQ 频率轴钳制必须按工作采样率域（ASRC 启用时跑在 48k/44.1k），
     * 否则 96k 下请求 30kHz 会越界进入 vendor 最小相位 IR 设计。 */
    const double eq_sr = (h->jdsp.fs > 0) ? (double)h->jdsp.fs : (double)h->sample_rate;
    const int n = build_eq_axis(txt, eq_sr, freqAx, gainAx, &interp, &op);
    free(txt);
    if (n < 2) {
        set_error(h, "eq.curve: invalid length (need >= 2 points, f:g;f:g;...)");
        return AURADSP_E_PARAM;
    }
    /* 先分配持久副本再提交（OOM 时不得改变引擎状态，否则回读与实配不符） */
    char* eq_curve_new = (char*)malloc((size_t)bytes + 1);
    if (!eq_curve_new) { set_error(h, "eq.curve: out of memory (copy)"); return AURADSP_E_IO; }
    memcpy(eq_curve_new, value, bytes);
    eq_curve_new[bytes] = 0;
    MultimodalEqualizerAxisInterpolation(&h->jdsp, interp, op, freqAx, gainAx);
    free(h->eq_curve);
    h->eq_curve = eq_curve_new;
    h->eq_curve_len = (size_t)bytes;
    eq_pool_reload(h);
    return AURADSP_OK;
}

static auradsp_status get_eq_curve(auradsp_handle h, void* out_value, uint32_t bytes) {
    /* S-10 修复：无副本分支也写 1 字节终末符，bytes<1 即理论越写。 */
    if (bytes < 1) return AURADSP_E_PARAM;
    if (!h->eq_curve) { *(char*)out_value = 0; return AURADSP_OK; }
    if (bytes < h->eq_curve_len + 1) { set_error(h, "eq.curve: buffer too small"); return AURADSP_E_PARAM; }
    memcpy(out_value, h->eq_curve, h->eq_curve_len + 1);
    return AURADSP_OK;
}

/* PLT-09（P-087，2026-12-13）：gmem 区分配失败可诊断。每个编译过的 VM 都占
 * 一个 gmem 区（P-075 在编译开头无条件分配，与脚本是否用到 gmem 无关）；
 * Windows 的区表上限 64，满了之后用到 gmem 的脚本编译失败（P-088；此前
 * 是执行时对空基址寻址、宿主进程访问违例），报文只有「Syntax error at
 * @init section」，与真写错脚本无从分辨。这里在编译前后各取一次
 * 分配器账目：期间有过分配失败，就在原错误码后面追加确切原因。原错误码
 * 必须保留——编译开头那次分配是无条件的，表满时连语法错误的脚本也会
 * 在窗口内失败一次，替换掉原错误码会把真正的语法错误盖掉。账目是
 * 进程级的：同进程其它线程恰在此窗口内分配失败会被归到本次调用上，
 * 诊断用途可以接受。 */
static std::string liveprogLoadError(int rc, int failedBefore) {
    AuraRamStats now;
    aura_eel_ram_stats(&now);
    std::string msg = checkErrorCode(rc);
    if (now.failed == failedBefore) return msg;
    msg += (now.limit > 0 && now.current >= now.limit)
        ? "; gmem region unavailable: per-process region table full (limit "
        : "; gmem region unavailable: allocation failed (limit ";
    msg += std::to_string(now.limit);
    msg += ", live ";
    msg += std::to_string(now.current);
    msg += "); every compiled Liveprog VM holds one region";
    return msg;
}

static auradsp_status set_liveprog_code(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes == 0 || bytes > 1024 * 1024) {
        set_error(h, "liveprog.code: invalid length (1..1MiB)");
        return AURADSP_E_PARAM;
    }
    /* APP1-20 修法二：编译在 ctrl_mutex 外进行，只串行化 liveprog 编译。 */
    std::lock_guard<std::mutex> compile_lk(h->lp_compile_mutex);
    if (h->destroying.load(std::memory_order_acquire)) {
        set_error(h, "liveprog.code: engine closed");
        return AURADSP_E_STATE;
    }
    char* buf = (char*)malloc((size_t)bytes + 1);
    if (!buf) { set_error(h, "liveprog.code: out of memory"); return AURADSP_E_IO; }
    memcpy(buf, value, bytes);
    buf[bytes] = 0;
    /* 先分配持久副本再编译：编译成功但副本 OOM 时不得留下「引擎已换脚本、
     * 回读仍是旧脚本」的分裂状态。 */
    char* lp_new = (char*)malloc((size_t)bytes + 1);
    if (!lp_new) {
        free(buf);
        set_error(h, "liveprog.code: out of memory (copy)");
        return AURADSP_E_IO;
    }
    memcpy(lp_new, value, bytes);
    lp_new[bytes] = 0;

    float fs = 48000.0f;
    float devFs = 48000.0f;
    int numCh = 2;
    float sliders[64] = {};
    {
        std::lock_guard<std::mutex> lk(h->ctrl_mutex);
        drain_latch_reconfigure(h);
        fs = h->jdsp.fs;
        devFs = (h->jdsp.trueSampleRate > 0.0f) ? h->jdsp.trueSampleRate : fs;
        numCh = (h->jdsp.numChannels > 0) ? h->jdsp.numChannels : 2;
        /* L14（owner 2026-12-25 裁定 A）：立体声重编译的滑块初值取宿主
         * 镜像 h->p.lp_param（最近一次 liveprog.paramN 写入值，默认 0），
         * 不读取活动 VM 寄存器；脚本在 @init/@slider 内自改的 slider 值
         * 不跨重编译保留，重编译后由宿主镜像值覆盖。 */
        for (int i = 0; i < 64; ++i)
            sliders[i] = h->p.lp_param[i].load(std::memory_order_relaxed);
    }

    AuraRamStats ramBefore;
    aura_eel_ram_stats(&ramBefore);
    LiveProg* slot = nullptr;
    const int rc = LiveProgCompilePrepare(&h->jdsp, buf, fs, devFs, numCh,
                                          sliders, &slot);
    free(buf);
    if (rc != 1) {
        free(lp_new);
        {
            std::lock_guard<std::mutex> lk(h->ctrl_mutex);
            h->lp_status = rc;
        }
        set_error(h, liveprogLoadError(rc, ramBefore.failed).c_str());
        return AURADSP_E_PARAM;
    }

    {
        std::lock_guard<std::mutex> lk(h->ctrl_mutex);
        if (h->destroying.load(std::memory_order_acquire)) {
            free(lp_new);
            set_error(h, "liveprog.code: engine closed");
            return AURADSP_E_STATE;
        }
        drain_latch_reconfigure(h);
        const float fsNow = h->jdsp.fs;
        const float devFsNow = (h->jdsp.trueSampleRate > 0.0f)
                                   ? h->jdsp.trueSampleRate : fsNow;
        const int numChNow = (h->jdsp.numChannels > 0) ? h->jdsp.numChannels : 2;
        LiveProgInstall(&h->jdsp, slot, fsNow, devFsNow, numChNow);
        lp_refresh_sliders(h);
        h->lp_status = 1;
        free(h->lp_code);
        h->lp_code = lp_new;
        h->lp_code_len = bytes;
        if (h->open.load()) apply_liveprog(h);
    }
    return AURADSP_OK;
}

static auradsp_status get_liveprog_code(auradsp_handle h, void* out_value, uint32_t bytes) {
    /* S-10 修复：无副本分支也写 1 字节终末符，bytes<1 即理论越写。 */
    if (bytes < 1) return AURADSP_E_PARAM;
    if (!h->lp_code) { *(char*)out_value = 0; return AURADSP_OK; }
    if (bytes < h->lp_code_len + 1) { set_error(h, "liveprog.code: buffer too small"); return AURADSP_E_PARAM; }
    memcpy(out_value, h->lp_code, h->lp_code_len + 1);
    return AURADSP_OK;
}

static auradsp_status set_liveprog_unload(auradsp_handle h, const void* /*value*/, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    h->p.lp_enable.store(0);
    /* B1：经 API 置活动快照 compileSucessfully=0（单次 int 写，x86 原子），
     * 取代原直接字段写——快照指针已由影子编译管理，禁越层访问。 */
    LiveProgUnload(&h->jdsp);
    h->lp_status = 0;
    if (h->open.load()) apply_liveprog(h);
    return AURADSP_OK;
}

static auradsp_status get_liveprog_status(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->lp_status;
    return AURADSP_OK;
}

/* ---- 多声道 Liveprog（liveprog.mc，方案 B）：与 liveprog.* 全套镜像 ---- */
static auradsp_status set_liveprogmc_code(auradsp_handle h, const void* value, uint32_t bytes) {
    if (!h->mc_lp) { set_error(h, "liveprogmc.code: host unavailable"); return AURADSP_E_IO; }
    if (bytes == 0 || bytes > 1024 * 1024) {
        set_error(h, "liveprogmc.code: invalid length (1..1MiB)");
        return AURADSP_E_PARAM;
    }
    /* APP1-20 修法二：编译在 ctrl_mutex 外进行，只串行化 liveprog 编译。 */
    std::lock_guard<std::mutex> compile_lk(h->lp_compile_mutex);
    if (h->destroying.load(std::memory_order_acquire)) {
        set_error(h, "liveprogmc.code: engine closed");
        return AURADSP_E_STATE;
    }
    char* buf = (char*)malloc((size_t)bytes + 1);
    if (!buf) { set_error(h, "liveprogmc.code: out of memory"); return AURADSP_E_IO; }
    memcpy(buf, value, bytes);
    buf[bytes] = 0;
    char* lp_new = (char*)malloc((size_t)bytes + 1);
    if (!lp_new) {
        free(buf);
        set_error(h, "liveprogmc.code: out of memory (copy)");
        return AURADSP_E_IO;
    }
    memcpy(lp_new, value, bytes);
    lp_new[bytes] = 0;

    float fs = 48000.0f;
    int channels = 2;
    float sliders[64] = {};
    bool sliderSet[64] = {};
    {
        std::lock_guard<std::mutex> lk(h->ctrl_mutex);
        drain_latch_reconfigure(h);
        fs = (h->jdsp.trueSampleRate > 0.0f) ? h->jdsp.trueSampleRate : h->jdsp.fs;
        const int cur_ch = h->pending_channels.load(std::memory_order_relaxed);
        channels = (cur_ch > 0) ? cur_ch : 2;
        for (int i = 0; i < 64; ++i) {
            sliders[i] = h->p.lp_mc_param[i].load(std::memory_order_relaxed);
            sliderSet[i] = h->lp_mc_param_set[i];
        }
    }

    AuraRamStats ramBefore;
    aura_eel_ram_stats(&ramBefore);
    McSlot* slot = nullptr;
    const int rc = mc_liveprog_prepare(h->mc_lp, buf, fs, channels,
                                       sliders, sliderSet, &slot);
    free(buf);
    if (rc != 1) {
        free(lp_new);
        {
            std::lock_guard<std::mutex> lk(h->ctrl_mutex);
            h->lp_mc_status = rc;
        }
        set_error(h, liveprogLoadError(rc, ramBefore.failed).c_str());
        return AURADSP_E_PARAM;
    }

    {
        std::lock_guard<std::mutex> lk(h->ctrl_mutex);
        if (h->destroying.load(std::memory_order_acquire)) {
            free(lp_new);
            set_error(h, "liveprogmc.code: engine closed");
            return AURADSP_E_STATE;
        }
        drain_latch_reconfigure(h);
        const float fsNow = (h->jdsp.trueSampleRate > 0.0f)
                                ? h->jdsp.trueSampleRate : h->jdsp.fs;
        const int cur_ch = h->pending_channels.load(std::memory_order_relaxed);
        const int chNow = (cur_ch > 0) ? cur_ch : 2;
        mc_liveprog_install(h->mc_lp, slot, fsNow, chNow);
        mc_lp_refresh_sliders(h);
        h->lp_mc_status = 1;
        free(h->lp_mc_code);
        h->lp_mc_code = lp_new;
        h->lp_mc_code_len = bytes;
        if (h->open.load()) apply_liveprogmc(h);
    }
    return AURADSP_OK;
}

static auradsp_status get_liveprogmc_code(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 1) return AURADSP_E_PARAM;
    if (!h->lp_mc_code) { *(char*)out_value = 0; return AURADSP_OK; }
    if (bytes < h->lp_mc_code_len + 1) { set_error(h, "liveprogmc.code: buffer too small"); return AURADSP_E_PARAM; }
    memcpy(out_value, h->lp_mc_code, h->lp_mc_code_len + 1);
    return AURADSP_OK;
}

static auradsp_status set_liveprogmc_unload(auradsp_handle h, const void* /*value*/, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    h->p.lp_mc_enable.store(0);
    mc_liveprog_unload(h->mc_lp);
    h->lp_mc_status = 0;
    if (h->open.load()) apply_liveprogmc(h);
    return AURADSP_OK;
}

static auradsp_status get_liveprogmc_status(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 4) return AURADSP_E_PARAM;
    *(int32_t*)out_value = h->lp_mc_status;
    return AURADSP_OK;
}

static auradsp_status set_graph_order(auradsp_handle h, const void* value, uint32_t bytes) {
    if (bytes < 16) return AURADSP_E_PARAM;
    char* ord = (char*)malloc((size_t)bytes + 1);
    if (!ord) { set_error(h, "graph.order: out of memory"); return AURADSP_E_IO; }
    memcpy(ord, value, bytes);
    ord[bytes] = 0;
    char filtered[512];
    const int flen = JamesDSPFilterVendorOrder(ord, filtered, (int)sizeof(filtered));
    free(ord);
    if (flen <= 0 || !strcmp(filtered, "output")) {
        set_error(h, "graph.order: parse failed (no vendor stage id found)");
        return AURADSP_E_PARAM;
    }
    const int rc = JamesDSPRebuildChain(&h->jdsp, filtered);
    if (rc != 0) {
        set_error(h, "graph.order: parse failed (invalid list, need all 12 stages exactly once)");
        return AURADSP_E_PARAM;
    }
    return AURADSP_OK;
}

static auradsp_status get_graph_effects(auradsp_handle h, void* out_value, uint32_t bytes) {
    if (bytes < 2048) return AURADSP_E_PARAM;
    struct Entry { const char* id; int tier; bool vendor; };
    static const Entry entries[] = {
        {"tube", 0, true}, {"bass", 0, true}, {"eq", 0, true},
        {"convolver", 2, true}, {"liveprog", 0, true}, {"crossfeed", 1, true},
        {"stereo", 0, true}, {"reverb", 2, true}, {"post", 0, false},
        {"limiter", 0, false}, {"comp", 2, true}, {"bassmono", 1, false},
        {"haas", 1, false}, {"exciter", 1, false}, {"gate", 1, false},
        {"filter", 1, false}, {"deesser", 1, false},
        {"dyneq", 1, false}, {"loudness", 1, false},
        {"arbmag", 2, true}, {"ddc", 1, true}, {"spatial", 1, false},
    };
    /* 用 RT 实际生效的拓扑回答，而不是 pending：切回矩阵后音频还要跑最后
     * 一块 MC，按 pending 会提前把固定级放成可拖动，图与声音短暂不一致。 */
    const bool discrete_mc = h->p.channels_mode.load(std::memory_order_relaxed) != 0;
    char* out = (char*)out_value;
    size_t used = 0;
    out[used++] = '[';
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        const Entry& e = entries[i];
        const char* reorderable = (!discrete_mc && e.vendor) ? "true" : "false";
        const int n = snprintf(out + used, bytes - used,
                               "%s{\"id\":\"%s\",\"tier\":%d,\"exposed\":true,\"reorderable\":%s}",
                               i ? "," : "", e.id, e.tier, reorderable);
        if (n < 0 || (size_t)n >= bytes - used) return AURADSP_E_PARAM;
        used += (size_t)n;
    }
    if (bytes - used < 2) return AURADSP_E_PARAM;
    out[used++] = ']';
    out[used] = 0;
    return AURADSP_OK;
}

/* ========================================================================= */
/*                          动态索引参数处理 (Indexed)                        */
/* ========================================================================= */

static auradsp_status handle_indexed_param_set(auradsp_handle h, const char* id, const void* value, uint32_t bytes) {
    if (!strncmp(id, "stereo.band", 11) && bytes >= 4) {
        const char d = id[11];
        if (d < '1' || d > '5' || id[12] != 0) { set_error(h, "param: unsupported (unknown param id)"); return AURADSP_E_PARAM; }
        const int idx = d - '1';
        float v = *(const float*)value;
        if (!std::isfinite(v)) { set_error(h, "param: rejected (NaN/Inf input)"); return AURADSP_E_PARAM; }
        if (v < 0.0f) v = 0.0f; if (v > 1.0f) v = 1.0f;
        h->p.stereo_band[idx].store(v, std::memory_order_relaxed);
        h->p.stereo_band_used.store(1);
        if (h->open.load()) apply_stereo(h);
        return AURADSP_OK;
    }
    if (!strncmp(id, "input.balance.", 14) && bytes >= 4) {
        const char d = id[14];
        if (d < '1' || d > '8' || id[15] != 0) { set_error(h, "param: unsupported (unknown input balance channel)"); return AURADSP_E_PARAM; }
        const int idx = d - '1';
        float v = *(const float*)value;
        if (!std::isfinite(v)) { set_error(h, "param: rejected (NaN/Inf input)"); return AURADSP_E_PARAM; }
        if (v < 0.0f) v = 0.0f; if (v > 2.0f) v = 2.0f;
        h->p.input_ch_gain[idx].store(v, std::memory_order_relaxed);
        return AURADSP_OK;
    }
    if (!strncmp(id, "liveprog.param", 14) && bytes >= 4) {
        char* end = nullptr;
        long n = strtol(id + 14, &end, 10);
        if (end == id + 14 || *end != '\0' || n < 1 || n > 64) {
            set_error(h, "param: unsupported (unknown param id)");
            return AURADSP_E_PARAM;
        }
        const int idx = (int)(n - 1);
        const float v = *(const float*)value;
        if (!std::isfinite(v)) { set_error(h, "param: rejected (NaN/Inf input)"); return AURADSP_E_PARAM; }
        /* ENG-09: publish via atomic + generation only; the RT
         * thread writes the VM register at the next block start.
         * Writing *lp_slider_ptr here raced script execution. */
        h->p.lp_param[idx].store(v, std::memory_order_relaxed);
        h->lp_param_gen[idx].fetch_add(1, std::memory_order_release);
        return AURADSP_OK;
    }
    if (!strncmp(id, "liveprogmc.param", 16) && bytes >= 4) {
        char* end = nullptr;
        long n = strtol(id + 16, &end, 10);
        if (end == id + 16 || *end != '\0' || n < 1 || n > 64) {
            set_error(h, "param: unsupported (unknown param id)");
            return AURADSP_E_PARAM;
        }
        const int idx = (int)(n - 1);
        const float v = *(const float*)value;
        if (!std::isfinite(v)) { set_error(h, "param: rejected (NaN/Inf input)"); return AURADSP_E_PARAM; }
        h->p.lp_mc_param[idx].store(v, std::memory_order_relaxed);
        h->lp_mc_param_set[idx] = true;
        mc_liveprog_set_slider(h->mc_lp, (int)n, v);
        return AURADSP_OK;
    }
    set_error(h, "param: unsupported (unknown param id)");
    return AURADSP_E_PARAM;
}

static auradsp_status handle_indexed_param_get(auradsp_handle h, const char* id, void* out_value, uint32_t bytes) {
    if (!strncmp(id, "stereo.band", 11) && bytes >= 4) {
        const char d = id[11];
        if (d < '1' || d > '5' || id[12] != 0) return AURADSP_E_PARAM;
        *(float*)out_value = h->p.stereo_band[d - '1'].load();
        return AURADSP_OK;
    }
    if (!strncmp(id, "input.balance.", 14) && bytes >= 4) {
        const char d = id[14];
        if (d < '1' || d > '8' || id[15] != 0) return AURADSP_E_PARAM;
        *(float*)out_value = h->p.input_ch_gain[d - '1'].load();
        return AURADSP_OK;
    }
    if (!strncmp(id, "liveprog.param", 14) && bytes >= 4) {
        char* end = nullptr;
        long n = strtol(id + 14, &end, 10);
        if (end == id + 14 || *end != '\0' || n < 1 || n > 64) {
            return AURADSP_E_PARAM;
        }
        *(float*)out_value = h->p.lp_param[n - 1].load();
        return AURADSP_OK;
    }
    if (!strncmp(id, "liveprogmc.param", 16) && bytes >= 4) {
        char* end = nullptr;
        long n = strtol(id + 16, &end, 10);
        if (end == id + 16 || *end != '\0' || n < 1 || n > 64) {
            return AURADSP_E_PARAM;
        }
        *(float*)out_value = h->p.lp_mc_param[n - 1].load();
        return AURADSP_OK;
    }
    return AURADSP_E_PARAM;
}

static auradsp_status get_gr_limiter(auradsp_handle h, void* out, uint32_t bytes) {
    if (!h || !out || bytes != 4) return AURADSP_E_PARAM;
    *(float*)out = h->gr_limiter.load(std::memory_order_relaxed);
    return AURADSP_OK;
}

static auradsp_status get_gr_comp(auradsp_handle h, void* out, uint32_t bytes) {
    if (!h || !out || bytes != 4) return AURADSP_E_PARAM;
    *(float*)out = h->gr_comp.load(std::memory_order_relaxed);
    return AURADSP_OK;
}

static auradsp_status get_gr_gate(auradsp_handle h, void* out, uint32_t bytes) {
    if (!h || !out || bytes != 4) return AURADSP_E_PARAM;
    *(float*)out = h->gr_gate.load(std::memory_order_relaxed);
    return AURADSP_OK;
}

static auradsp_status get_gr_dyneq(auradsp_handle h, void* out, uint32_t bytes) {
    if (!h || !out || bytes != 4) return AURADSP_E_PARAM;
    float g0 = h->gr_dyneq[0].load(std::memory_order_relaxed);
    float g1 = h->gr_dyneq[1].load(std::memory_order_relaxed);
    float g2 = h->gr_dyneq[2].load(std::memory_order_relaxed);
    float max_gr = g0 > g1 ? (g0 > g2 ? g0 : g2) : (g1 > g2 ? g1 : g2);
    *(float*)out = max_gr;
    return AURADSP_OK;
}

static auradsp_status get_gr_dyneq_b1(auradsp_handle h, void* out, uint32_t bytes) {
    if (!h || !out || bytes != 4) return AURADSP_E_PARAM;
    *(float*)out = h->gr_dyneq[0].load(std::memory_order_relaxed);
    return AURADSP_OK;
}

static auradsp_status get_gr_dyneq_b2(auradsp_handle h, void* out, uint32_t bytes) {
    if (!h || !out || bytes != 4) return AURADSP_E_PARAM;
    *(float*)out = h->gr_dyneq[1].load(std::memory_order_relaxed);
    return AURADSP_OK;
}

static auradsp_status get_gr_dyneq_b3(auradsp_handle h, void* out, uint32_t bytes) {
    if (!h || !out || bytes != 4) return AURADSP_E_PARAM;
    *(float*)out = h->gr_dyneq[2].load(std::memory_order_relaxed);
    return AURADSP_OK;
}

/* ========================================================================= */
/*                          宏展开构建静态描述表                              */
/* ========================================================================= */

#define PARAM_FLOAT(id, member, min_val, max_val, hook) \
    { (id), ParamType::kFloat, offsetof(Params, member), (float)(min_val), (float)(max_val), (hook), nullptr, nullptr }

#define PARAM_INT(id, member, min_val, max_val, hook) \
    { (id), ParamType::kInt32, offsetof(Params, member), (float)(min_val), (float)(max_val), (hook), nullptr, nullptr }

#define PARAM_BOOL(id, member, hook) \
    { (id), ParamType::kBool, offsetof(Params, member), 0.0f, 1.0f, (hook), nullptr, nullptr }

#define PARAM_CUSTOM(id, custom_set_fn, custom_get_fn) \
    { (id), ParamType::kInt32, kNoOffset, 0.0f, 0.0f, nullptr, (custom_set_fn), (custom_get_fn) }

#define PARAM_CUSTOM_SET_ONLY(id, custom_set_fn) \
    { (id), ParamType::kInt32, kNoOffset, 0.0f, 0.0f, nullptr, (custom_set_fn), nullptr }

#define PARAM_CUSTOM_GET_ONLY(id, custom_get_fn) \
    { (id), ParamType::kInt32, kNoOffset, 0.0f, 0.0f, nullptr, nullptr, (custom_get_fn) }

#define PARAM_CUSTOM_SET_STANDARD_GET(id, member, type, custom_set_fn) \
    { (id), (type), offsetof(Params, member), 0.0f, 0.0f, nullptr, (custom_set_fn), nullptr }

static const EngineParamDesc kEngineParamTable[] = {
    // 01 电子管 (Tube)
    PARAM_BOOL("tube.enable", tube_enable, hook_tube_enable),
    PARAM_FLOAT("tube.gain", tube_gain, -3.0f, 12.0f, hook_tube_gain),
    PARAM_INT("tube.style", tube_style, 0, 2, hook_tube_style),
    PARAM_FLOAT("tube.mix", tube_mix, 0.0f, 1.0f, hook_tube_mix),
    PARAM_FLOAT("tube.compensation", tube_compensation, -12.0f, 12.0f, hook_tube_compensation),
    PARAM_FLOAT("tube.outgain", tube_outgain, -12.0f, 6.0f, hook_fx_gains),
    PARAM_BOOL("tube.autogain", tube_autogain, hook_fx_gains),
    PARAM_INT("tube.channels", tube_channels, 0, 255, nullptr),
    PARAM_INT("tube.channel_mask", tube_channels, 0, 255, nullptr),  /* deprecated alias of tube.channels */
    PARAM_BOOL("tube.oversample", tube_oversample, nullptr),

    // 02 动态压限 (Compressor)
    PARAM_BOOL("comp.enable", comp_enable, hook_comp_enable),
    PARAM_FLOAT("comp.threshold", comp_threshold, -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.ratio", comp_ratio, 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.knee", comp_knee, 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.mix", comp_mix, 0.0f, 1.0f, hook_comp_update),
    PARAM_FLOAT("comp.attack", comp_attack, 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.release", comp_release, 0.02f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.sc_hpf", comp_sc_hpf, 0.0f, 1000.0f, hook_comp_update),
    PARAM_BOOL("comp.mb_enable", comp_mb_enable, hook_comp_update),
    PARAM_FLOAT("comp.band1.threshold", comp_band_thr[0], -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.band1.ratio", comp_band_ratio[0], 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.band1.knee", comp_band_knee[0], 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.band1.attack", comp_band_attack[0], 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.band1.release", comp_band_release[0], 0.02f, 0.5f, hook_comp_update),
    PARAM_BOOL("comp.band1.enable", comp_band_enable[0], hook_comp_update),
    PARAM_BOOL("comp.band1.solo", comp_band_solo[0], hook_comp_update),
    PARAM_BOOL("comp.band1.mute", comp_band_mute[0], hook_comp_update),
    PARAM_FLOAT("comp.band2.threshold", comp_band_thr[1], -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.band2.ratio", comp_band_ratio[1], 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.band2.knee", comp_band_knee[1], 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.band2.attack", comp_band_attack[1], 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.band2.release", comp_band_release[1], 0.02f, 0.5f, hook_comp_update),
    PARAM_BOOL("comp.band2.enable", comp_band_enable[1], hook_comp_update),
    PARAM_BOOL("comp.band2.solo", comp_band_solo[1], hook_comp_update),
    PARAM_BOOL("comp.band2.mute", comp_band_mute[1], hook_comp_update),
    PARAM_FLOAT("comp.band3.threshold", comp_band_thr[2], -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.band3.ratio", comp_band_ratio[2], 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.band3.knee", comp_band_knee[2], 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.band3.attack", comp_band_attack[2], 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.band3.release", comp_band_release[2], 0.02f, 0.5f, hook_comp_update),
    PARAM_BOOL("comp.band3.enable", comp_band_enable[2], hook_comp_update),
    PARAM_BOOL("comp.band3.solo", comp_band_solo[2], hook_comp_update),
    PARAM_BOOL("comp.band3.mute", comp_band_mute[2], hook_comp_update),
    PARAM_FLOAT("comp.band4.threshold", comp_band_thr[3], -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.band4.ratio", comp_band_ratio[3], 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.band4.knee", comp_band_knee[3], 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.band4.attack", comp_band_attack[3], 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.band4.release", comp_band_release[3], 0.02f, 0.5f, hook_comp_update),
    PARAM_BOOL("comp.band4.enable", comp_band_enable[3], hook_comp_update),
    PARAM_BOOL("comp.band4.solo", comp_band_solo[3], hook_comp_update),
    PARAM_BOOL("comp.band4.mute", comp_band_mute[3], hook_comp_update),
    PARAM_FLOAT("comp.band5.threshold", comp_band_thr[4], -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.band5.ratio", comp_band_ratio[4], 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.band5.knee", comp_band_knee[4], 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.band5.attack", comp_band_attack[4], 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.band5.release", comp_band_release[4], 0.02f, 0.5f, hook_comp_update),
    PARAM_BOOL("comp.band5.enable", comp_band_enable[4], hook_comp_update),
    PARAM_BOOL("comp.band5.solo", comp_band_solo[4], hook_comp_update),
    PARAM_BOOL("comp.band5.mute", comp_band_mute[4], hook_comp_update),
    PARAM_FLOAT("comp.band6.threshold", comp_band_thr[5], -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.band6.ratio", comp_band_ratio[5], 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.band6.knee", comp_band_knee[5], 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.band6.attack", comp_band_attack[5], 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.band6.release", comp_band_release[5], 0.02f, 0.5f, hook_comp_update),
    PARAM_BOOL("comp.band6.enable", comp_band_enable[5], hook_comp_update),
    PARAM_BOOL("comp.band6.solo", comp_band_solo[5], hook_comp_update),
    PARAM_BOOL("comp.band6.mute", comp_band_mute[5], hook_comp_update),
    PARAM_FLOAT("comp.band7.threshold", comp_band_thr[6], -48.0f, 0.0f, hook_comp_update),
    PARAM_FLOAT("comp.band7.ratio", comp_band_ratio[6], 1.0f, 20.0f, hook_comp_update),
    PARAM_FLOAT("comp.band7.knee", comp_band_knee[6], 0.0f, 18.0f, hook_comp_update),
    PARAM_FLOAT("comp.band7.attack", comp_band_attack[6], 0.001f, 0.5f, hook_comp_update),
    PARAM_FLOAT("comp.band7.release", comp_band_release[6], 0.02f, 0.5f, hook_comp_update),
    PARAM_BOOL("comp.band7.enable", comp_band_enable[6], hook_comp_update),
    PARAM_BOOL("comp.band7.solo", comp_band_solo[6], hook_comp_update),
    PARAM_BOOL("comp.band7.mute", comp_band_mute[6], hook_comp_update),
    PARAM_CUSTOM_SET_ONLY("comp.bandpack", set_comp_bandpack),
    PARAM_INT("comp.granularity", comp_granularity, 0, 4, hook_comp_update),
    PARAM_INT("comp.tfresolution", comp_tfresolution, 0, 3, hook_comp_update),
    PARAM_FLOAT("comp.freq1", comp_freq[0], 20.0f, 20000.0f, hook_comp_update),
    PARAM_FLOAT("comp.freq2", comp_freq[1], 20.0f, 20000.0f, hook_comp_update),
    PARAM_FLOAT("comp.freq3", comp_freq[2], 20.0f, 20000.0f, hook_comp_update),
    PARAM_FLOAT("comp.freq4", comp_freq[3], 20.0f, 20000.0f, hook_comp_update),
    PARAM_FLOAT("comp.freq5", comp_freq[4], 20.0f, 20000.0f, hook_comp_update),
    PARAM_FLOAT("comp.freq6", comp_freq[5], 20.0f, 20000.0f, hook_comp_update),
    PARAM_FLOAT("comp.freq7", comp_freq[6], 20.0f, 20000.0f, hook_comp_update),
    PARAM_FLOAT("comp.gain1", comp_gain[0], -1.2f, 1.2f, hook_comp_update),
    PARAM_FLOAT("comp.gain2", comp_gain[1], -1.2f, 1.2f, hook_comp_update),
    PARAM_FLOAT("comp.gain3", comp_gain[2], -1.2f, 1.2f, hook_comp_update),
    PARAM_FLOAT("comp.gain4", comp_gain[3], -1.2f, 1.2f, hook_comp_update),
    PARAM_FLOAT("comp.gain5", comp_gain[4], -1.2f, 1.2f, hook_comp_update),
    PARAM_FLOAT("comp.gain6", comp_gain[5], -1.2f, 1.2f, hook_comp_update),
    PARAM_FLOAT("comp.gain7", comp_gain[6], -1.2f, 1.2f, hook_comp_update),
    PARAM_FLOAT("comp.outgain", comp_outgain, -12.0f, 6.0f, hook_fx_gains),
    PARAM_BOOL("comp.autogain", comp_autogain, hook_fx_gains),
    PARAM_INT("comp.channels", comp_channels, 0, 255, hook_comp_channels),
    PARAM_INT("comp.channel_mask", comp_channels, 0, 255, hook_comp_channels),  /* deprecated alias of comp.channels */
    /* WP0 脚手架：0=逐声道 8 实例，1=超预算时逐对降级（WP3 消费）。 */
    PARAM_CUSTOM_SET_STANDARD_GET("comp.mode", comp_mode, ParamType::kInt32, set_comp_mode),

    // 03 卷积混响 (Convolver)
    PARAM_CUSTOM_SET_STANDARD_GET("convolver.enable", conv_enable, ParamType::kBool, set_convolver_enable),
    PARAM_CUSTOM_SET_STANDARD_GET("convolver.mix", conv_mix, ParamType::kFloat, set_convolver_mix),
    PARAM_CUSTOM_SET_ONLY("convolver.ir.path", set_convolver_ir_path),
    PARAM_CUSTOM_SET_ONLY("convolver.clear", set_convolver_clear),
    PARAM_CUSTOM_GET_ONLY("convolver.ready", get_convolver_ready),
    PARAM_CUSTOM_GET_ONLY("convolver.ir.frames", get_convolver_ir_frames),
    PARAM_CUSTOM_GET_ONLY("convolver.ir.channels", get_convolver_ir_channels),
    PARAM_CUSTOM_GET_ONLY("convolver.ir.srcRate", get_convolver_ir_src_rate),
    PARAM_CUSTOM_GET_ONLY("convolver.ir.peak", get_convolver_ir_peak),
    PARAM_CUSTOM_GET_ONLY("convolver.ir.spectrum", get_convolver_ir_spectrum),

    // 04 空间校正 (VDC / DDC)
    PARAM_CUSTOM_SET_ONLY("ddc.load", set_ddc_load),
    PARAM_CUSTOM_SET_STANDARD_GET("ddc.enable", ddc_enable, ParamType::kBool, set_ddc_enable),
    PARAM_CUSTOM_GET_ONLY("ddc.ready", get_ddc_ready),

    // 05 任意响应 EQ (ArbMag)
    PARAM_CUSTOM_SET_STANDARD_GET("arbmag.enable", arbmag_enable, ParamType::kBool, set_arbmag_enable),
    PARAM_CUSTOM("arbmag.string", set_arbmag_string, get_arbmag_string),
    PARAM_FLOAT("arbmag.outgain", arbmag_outgain, -12.0f, 6.0f, hook_fx_gains),
    PARAM_BOOL("arbmag.autogain", arbmag_autogain, hook_fx_gains),
    PARAM_CUSTOM_GET_ONLY("arbmag.ready", get_arbmag_ready),
    PARAM_CUSTOM_GET_ONLY("arbmag.nodeCount", get_arbmag_node_count),
    PARAM_INT("arbmag.channels", arbmag_channels, 0, 255, nullptr),
    PARAM_INT("arbmag.channel_mask", arbmag_channels, 0, 255, nullptr),  /* deprecated alias of arbmag.channels */

    // 06 心理声学低音 (Bass Boost & Harmonics)
    PARAM_BOOL("bass.enable", bass_enable, hook_bass_enable),
    PARAM_FLOAT("bass.gain", bass_gain, 0.0f, 15.0f, hook_bass_gain),
    PARAM_CUSTOM("bass.intensity", set_bass_intensity, get_bass_intensity),
    PARAM_FLOAT("bass.outgain", bass_outgain, -12.0f, 6.0f, hook_fx_gains),
    PARAM_BOOL("bass.autogain", bass_autogain, hook_fx_gains),
    PARAM_FLOAT("bass.harmonics", bass_harmonics, 0.0f, 1.0f, nullptr),
    PARAM_FLOAT("bass.harmonicblend", bass_harmonicblend, 0.0f, 1.0f, nullptr),
    /* H-04：模式与 UI setBassMode 同口径，在引擎内应用谐波配方；
     * 0 保留当前 blend，1/2 分别写死 harmonics/blend。 */
    PARAM_INT("bass.mode", bass_mode, 0, 3, hook_bass_mode),
    PARAM_FLOAT("bass.subfreq", bass_subfreq, 10.0f, 40.0f, nullptr),
    PARAM_FLOAT("bass.cutoff", bass_cutoff_f, 30.0f, 300.0f, nullptr),
    PARAM_BOOL("bass.oversample", bass_oversample, nullptr),

    // 07 多模态均衡 (Multimodal EQ)
    PARAM_BOOL("eq.enable", eq_enable, hook_eq_enable),
    PARAM_CUSTOM("eq.curve", set_eq_curve, get_eq_curve),
    PARAM_FLOAT("eq.outgain", eq_outgain, -12.0f, 6.0f, hook_fx_gains),
    PARAM_BOOL("eq.autogain", eq_autogain, hook_fx_gains),
    PARAM_INT("eq.channels", eq_channels, 0, 255, nullptr),
    PARAM_INT("eq.channel_mask", eq_channels, 0, 255, nullptr),  /* deprecated alias of eq.channels */

    // 08 混响 (Reverb；freeverb.* 为自定义参数/兼容别名)
    PARAM_CUSTOM_SET_STANDARD_GET("reverb.preset", reverb_preset, ParamType::kInt32, set_reverb_preset),
    /* WP0 脚手架：混响边界。predelay 仅立体声自定义路径消费（WP2），
     * lfe 仅 MC FDN 路径消费（WP1）；engine 为只读诊断。 */
    PARAM_FLOAT("reverb.predelay", reverb_predelay, 0.0f, 100.0f, hook_reverb_custom),
    PARAM_BOOL("reverb.lfe", reverb_lfe, nullptr),
    PARAM_CUSTOM("reverb.engine", set_reverb_engine_readonly, get_reverb_engine),
    PARAM_FLOAT("reverb.outgain", reverb_outgain, -12.0f, 6.0f, hook_fx_gains),
    PARAM_BOOL("reverb.autogain", reverb_autogain, hook_reverb_autogain),
    /* WP1：Freeverb 已退役；freeverb.enable 仅为 reverb.preset 的 deprecated
     * 写别名（1 → 若关闭则设预设 0；0 → -1）。 */
    PARAM_CUSTOM_SET_STANDARD_GET("freeverb.enable", fv_enable, ParamType::kBool,
                                  set_freeverb_enable_alias),
    PARAM_FLOAT("freeverb.decay", fv_decay, 0.0f, 1.0f, hook_reverb_custom),
    PARAM_FLOAT("freeverb.damp", fv_damp, 0.0f, 1.0f, hook_reverb_custom),
    PARAM_FLOAT("freeverb.wet", fv_wet, 0.0f, 1.0f, hook_reverb_custom),
    PARAM_FLOAT("freeverb.dry", fv_dry, 0.0f, 1.0f, hook_reverb_custom),
    PARAM_FLOAT("freeverb.roomsize", fv_roomsize, 0.5f, 2.5f, hook_reverb_custom),
    PARAM_FLOAT("freeverb.width", fv_width, 0.2f, 2.0f, hook_reverb_custom),

    // 09 动态均衡 (Dynamic EQ)
    PARAM_BOOL("dyneq.enable", dyneq_enable, nullptr),
    PARAM_FLOAT("dyneq.attack", dyneq_attack, 0.1f, 100.0f, hook_dyneq_attack),
    PARAM_FLOAT("dyneq.release", dyneq_release, 10.0f, 1000.0f, hook_dyneq_release),
    PARAM_FLOAT("dyneq.b1.attack", dyneq_b1_attack, 0.1f, 100.0f, nullptr),
    PARAM_FLOAT("dyneq.b1.release", dyneq_b1_release, 10.0f, 1000.0f, nullptr),
    PARAM_FLOAT("dyneq.b2.attack", dyneq_b2_attack, 0.1f, 100.0f, nullptr),
    PARAM_FLOAT("dyneq.b2.release", dyneq_b2_release, 10.0f, 1000.0f, nullptr),
    PARAM_FLOAT("dyneq.b3.attack", dyneq_b3_attack, 0.1f, 100.0f, nullptr),
    PARAM_FLOAT("dyneq.b3.release", dyneq_b3_release, 10.0f, 1000.0f, nullptr),
    PARAM_FLOAT("dyneq.low.attack", dyneq_b1_attack, 0.1f, 100.0f, nullptr),  /* deprecated alias of dyneq.b1.attack */
    PARAM_FLOAT("dyneq.low.release", dyneq_b1_release, 10.0f, 1000.0f, nullptr),  /* deprecated alias of dyneq.b1.release */
    PARAM_FLOAT("dyneq.mid.attack", dyneq_b2_attack, 0.1f, 100.0f, nullptr),  /* deprecated alias of dyneq.b2.attack */
    PARAM_FLOAT("dyneq.mid.release", dyneq_b2_release, 10.0f, 1000.0f, nullptr),  /* deprecated alias of dyneq.b2.release */
    PARAM_FLOAT("dyneq.high.attack", dyneq_b3_attack, 0.1f, 100.0f, nullptr),  /* deprecated alias of dyneq.b3.attack */
    PARAM_FLOAT("dyneq.high.release", dyneq_b3_release, 10.0f, 1000.0f, nullptr),  /* deprecated alias of dyneq.b3.release */
    PARAM_FLOAT("dyneq.band1.attack", dyneq_b1_attack, 0.1f, 100.0f, nullptr),  /* deprecated alias of dyneq.b1.attack */
    PARAM_FLOAT("dyneq.band1.release", dyneq_b1_release, 10.0f, 1000.0f, nullptr),  /* deprecated alias of dyneq.b1.release */
    PARAM_FLOAT("dyneq.band2.attack", dyneq_b2_attack, 0.1f, 100.0f, nullptr),  /* deprecated alias of dyneq.b2.attack */
    PARAM_FLOAT("dyneq.band2.release", dyneq_b2_release, 10.0f, 1000.0f, nullptr),  /* deprecated alias of dyneq.b2.release */
    PARAM_FLOAT("dyneq.band3.attack", dyneq_b3_attack, 0.1f, 100.0f, nullptr),  /* deprecated alias of dyneq.b3.attack */
    PARAM_FLOAT("dyneq.band3.release", dyneq_b3_release, 10.0f, 1000.0f, nullptr),  /* deprecated alias of dyneq.b3.release */
    PARAM_BOOL("dyneq.low.enable", dyneq_l_enable, nullptr),
    PARAM_FLOAT("dyneq.low.freq", dyneq_l_freq, 20.0f, 500.0f, nullptr),
    PARAM_FLOAT("dyneq.low.q", dyneq_l_q, 0.5f, 2.0f, nullptr),
    PARAM_FLOAT("dyneq.low.gain", dyneq_l_gain, -12.0f, 12.0f, nullptr),
    PARAM_FLOAT("dyneq.low.range", dyneq_l_range, 0.0f, 24.0f, nullptr),
    PARAM_FLOAT("dyneq.low.threshold", dyneq_l_threshold, -60.0f, 0.0f, nullptr),
    PARAM_BOOL("dyneq.mid.enable", dyneq_m_enable, nullptr),
    PARAM_FLOAT("dyneq.mid.freq", dyneq_m_freq, 200.0f, 8000.0f, nullptr),
    PARAM_FLOAT("dyneq.mid.q", dyneq_m_q, 0.3f, 10.0f, nullptr),
    PARAM_FLOAT("dyneq.mid.gain", dyneq_m_gain, -12.0f, 12.0f, nullptr),
    PARAM_FLOAT("dyneq.mid.range", dyneq_m_range, 0.0f, 24.0f, nullptr),
    PARAM_FLOAT("dyneq.mid.threshold", dyneq_m_threshold, -60.0f, 0.0f, nullptr),
    PARAM_BOOL("dyneq.high.enable", dyneq_h_enable, nullptr),
    PARAM_FLOAT("dyneq.high.freq", dyneq_h_freq, 2000.0f, 20000.0f, nullptr),
    PARAM_FLOAT("dyneq.high.q", dyneq_h_q, 0.5f, 2.0f, nullptr),
    PARAM_FLOAT("dyneq.high.gain", dyneq_h_gain, -12.0f, 12.0f, nullptr),
    PARAM_FLOAT("dyneq.high.range", dyneq_h_range, 0.0f, 24.0f, nullptr),
    PARAM_FLOAT("dyneq.high.threshold", dyneq_h_threshold, -60.0f, 0.0f, nullptr),
    PARAM_INT("dyneq.channels", dyneq_channels, 0, 255, nullptr),
    PARAM_INT("dyneq.channel_mask", dyneq_channels, 0, 255, nullptr),  /* deprecated alias of dyneq.channels */

    // 10 空间立体声与声场 (Stereo & Spatial)
    PARAM_BOOL("stereo.enable", stereo_enable, hook_stereo_enable),
    PARAM_FLOAT("stereo.mix", stereo_mix, 0.0f, 1.0f, hook_stereo_mix),
    PARAM_BOOL("stereo.bandUsed", stereo_band_used, hook_stereo_band_used),
    PARAM_BOOL("haas.enable", haas_enable, nullptr),
    PARAM_FLOAT("haas.delay", haas_delay_ms, 0.0f, 25.0f, nullptr),
    PARAM_FLOAT("haas.mix", haas_mix, 0.0f, 1.0f, nullptr),
    PARAM_INT("haas.side", haas_side, 0, 1, nullptr),
    PARAM_BOOL("crossfeed.enable", xfeed_enable, hook_crossfeed_enable),
    PARAM_INT("crossfeed.mode", xfeed_mode, 0, 3, hook_crossfeed_mode),
    PARAM_FLOAT("crossfeed.fcut", xfeed_fcut, 300.0f, 2000.0f, hook_crossfeed_custom),
    PARAM_FLOAT("crossfeed.feed", xfeed_feed, 1.0f, 15.0f, hook_crossfeed_custom),
    PARAM_BOOL("spatial.enable", spatial_enable, hook_spatial_enable),
    PARAM_INT("spatial.style", spatial_style, 0, 3, hook_spatial_style),
    PARAM_FLOAT("spatial.room", spatial_room, 0.0f, 1.0f, hook_spatial_custom_param),
    PARAM_FLOAT("spatial.width", spatial_width, 0.5f, 1.5f, hook_spatial_custom_param),
    PARAM_FLOAT("spatial.center", spatial_center, 0.0f, 1.0f, hook_spatial_custom_param),
    PARAM_FLOAT("spatial.outgain", spatial_outgain, -12.0f, 6.0f, nullptr),
    PARAM_BOOL("spatial.autogain", spatial_autogain, hook_spatial_autogain),
    PARAM_FLOAT("spatial.mix", spatial_mix, 0.0f, 1.0f, nullptr),
    PARAM_FLOAT("spatial.elevation", spatial_elevation, -30.0f, 30.0f, nullptr),
    PARAM_BOOL("spatial.binaural", spatial_binaural, hook_spatial_binaural),
    /* BUG-S01：输出目标（0=auto/旧行为、1=耳机、2=扬声器）定义在自定义
     * 数值段末尾（mode.latency 之后），以保持 APO 参数块存量序号不移位。 */
    /* WP1：spatial.fdn/spatial.late 已从 UI/语义移除；保留 deprecated 写别名
     * 迁移旧会话（见 set_spatial_fdn_alias / set_spatial_late_alias）。 */
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.fdn", spatial_fdn, ParamType::kBool,
                                  set_spatial_fdn_alias),
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.late", spatial_late, ParamType::kFloat,
                                  set_spatial_late_alias),
    PARAM_FLOAT("spatial.headazim", spatial_headazim, -180.0f, 180.0f, nullptr),
    PARAM_BOOL("spatial.headtrack", spatial_headtrack, nullptr),

    // 11 低频与滤波处理 (BassMono, Shelf, Filter)
    PARAM_BOOL("bassmono.enable", bassmono_enable, hook_bassmono_enable),
    PARAM_FLOAT("bassmono.freq", bassmono_freq, 20.0f, 300.0f, nullptr),
    /* WP0 脚手架：标准四对多选 + 全局合并（WP4 消费）。 */
    PARAM_CUSTOM_SET_STANDARD_GET("bassmono.pairs", bassmono_pairs, ParamType::kInt32, set_bassmono_pairs),
    PARAM_CUSTOM_SET_STANDARD_GET("bassmono.merge", bassmono_merge, ParamType::kInt32, set_bassmono_merge),
    PARAM_BOOL("shelf.enable", shelf_enable, hook_shelf_enable),
    PARAM_FLOAT("shelf.freq", shelf_freq, 40.0f, 400.0f, hook_shelf_recalc),
    PARAM_FLOAT("shelf.gain", shelf_gain, -15.0f, 15.0f, hook_shelf_recalc),
    PARAM_INT("shelf.channels", shelf_channels, 0, 255, hook_shelf_channels),
    PARAM_INT("shelf.channel_mask", shelf_channels, 0, 255, hook_shelf_channels),  /* deprecated alias of shelf.channels */
    PARAM_BOOL("filter.enable", filter_enable, hook_filter_enable),
    PARAM_INT("filter.type", filter_type, 0, 2, hook_filter_recalc),
    PARAM_FLOAT("filter.freq", filter_freq, 20.0f, 20000.0f, hook_filter_recalc),
    PARAM_FLOAT("filter.q", filter_q, 0.3f, 10.0f, hook_filter_recalc),
    PARAM_INT("filter.channels", filter_channels, 0, 255, hook_filter_channels),
    PARAM_INT("filter.channel_mask", filter_channels, 0, 255, hook_filter_channels),  /* deprecated alias of filter.channels */

    // 12 信号与动态修整 (Exciter, Gate, Deesser, Loudness)
    PARAM_BOOL("exciter.enable", exciter_enable, nullptr),
    PARAM_FLOAT("exciter.amount", exciter_amount, 0.0f, 1.0f, nullptr),
    PARAM_FLOAT("exciter.hifreq", exciter_hifreq, 3000.0f, 10000.0f, nullptr),
    PARAM_FLOAT("exciter.even", exciter_even, 0.0f, 1.0f, nullptr),
    PARAM_INT("exciter.channels", exciter_channels, 0, 255, nullptr),
    PARAM_INT("exciter.channel_mask", exciter_channels, 0, 255, nullptr),  /* deprecated alias of exciter.channels */
    PARAM_BOOL("exciter.oversample", exciter_oversample, nullptr),
    PARAM_BOOL("gate.enable", gate_enable, hook_gate_enable),
    PARAM_FLOAT("gate.threshold", gate_threshold, -60.0f, 0.0f, nullptr),
    PARAM_FLOAT("gate.attack", gate_attack, 1.0f, 100.0f, nullptr),
    PARAM_FLOAT("gate.release", gate_release, 10.0f, 500.0f, nullptr),
    PARAM_FLOAT("gate.hysteresis", gate_hysteresis, 0.0f, 12.0f, nullptr),
    PARAM_FLOAT("gate.range", gate_range, -80.0f, 0.0f, nullptr),
    PARAM_FLOAT("gate.hold", gate_hold_ms, 0.0f, 500.0f, nullptr),
    PARAM_FLOAT("gate.hold_ms", gate_hold_ms, 0.0f, 500.0f, nullptr),  /* deprecated alias of gate.hold */
    PARAM_BOOL("gate.autogain", gate_autogain, hook_gate_autogain),
    PARAM_INT("gate.channels", gate_channels, 0, 255, hook_gate_channels),
    PARAM_INT("gate.channel_mask", gate_channels, 0, 255, hook_gate_channels),  /* deprecated alias of gate.channels */
    PARAM_BOOL("deesser.enable", deesser_enable, hook_deesser_enable),
    PARAM_FLOAT("deesser.freq", deesser_freq, 2000.0f, 10000.0f, nullptr),
    PARAM_FLOAT("deesser.amount", deesser_amount, 0.0f, 1.0f, nullptr),
    PARAM_FLOAT("deesser.threshold", deesser_threshold, -48.0f, -6.0f, nullptr),
    PARAM_CUSTOM_SET_STANDARD_GET("deesser.channels", deesser_channels,
                                  ParamType::kInt32, set_deesser_channels),
    PARAM_BOOL("loudness.enable", loudness_enable, nullptr),
    PARAM_FLOAT("loudness.amount", loudness_amount, 0.0f, 1.0f, nullptr),
    PARAM_INT("loudness.channels", loudness_channels, 0, 255, nullptr),
    PARAM_INT("loudness.channel_mask", loudness_channels, 0, 255, nullptr),  /* deprecated alias of loudness.channels */

    // 13 实时可编程 (Liveprog)
    PARAM_BOOL("liveprog.enable", lp_enable, hook_liveprog_enable),
    PARAM_CUSTOM("liveprog.code", set_liveprog_code, get_liveprog_code),
    PARAM_CUSTOM_SET_ONLY("liveprog.unload", set_liveprog_unload),
    PARAM_CUSTOM_GET_ONLY("liveprog.status", get_liveprog_status),
    PARAM_BOOL("liveprogmc.enable", lp_mc_enable, hook_liveprogmc_enable),
    PARAM_CUSTOM("liveprogmc.code", set_liveprogmc_code, get_liveprogmc_code),
    PARAM_CUSTOM_SET_ONLY("liveprogmc.unload", set_liveprogmc_unload),
    PARAM_CUSTOM_GET_ONLY("liveprogmc.status", get_liveprogmc_status),

    // 14 输入输出与全局配置 (Input, Post Gain, Limiter, System)
    PARAM_FLOAT("input.gain", input_gain, -15.0f, 15.0f, nullptr),
    PARAM_FLOAT("post.gain", post_gain, -15.0f, 15.0f, hook_post_gain),
    /* WP5：逐声道输出补偿（默认 0 dB）。c0/c1 联动 vendor 路径 postGainCh */
    PARAM_FLOAT("post.gain.c0", post_gain_ch[0], -15.0f, 15.0f, hook_post_gain),
    PARAM_FLOAT("post.gain.c1", post_gain_ch[1], -15.0f, 15.0f, hook_post_gain),
    PARAM_FLOAT("post.gain.c2", post_gain_ch[2], -15.0f, 15.0f, nullptr),
    PARAM_FLOAT("post.gain.c3", post_gain_ch[3], -15.0f, 15.0f, nullptr),
    PARAM_FLOAT("post.gain.c4", post_gain_ch[4], -15.0f, 15.0f, nullptr),
    PARAM_FLOAT("post.gain.c5", post_gain_ch[5], -15.0f, 15.0f, nullptr),
    PARAM_FLOAT("post.gain.c6", post_gain_ch[6], -15.0f, 15.0f, nullptr),
    PARAM_FLOAT("post.gain.c7", post_gain_ch[7], -15.0f, 15.0f, nullptr),
    PARAM_BOOL("limiter.enable", limiter_enable, hook_limiter_enable),
    PARAM_INT("limiter.channels", limiter_channels, 0, 255, nullptr),
    PARAM_INT("limiter.channel_mask", limiter_channels, 0, 255, nullptr),  /* deprecated alias of limiter.channels */
    PARAM_FLOAT("limiter.release", limiter_release_ms, 10.0f, 500.0f, nullptr),
    PARAM_FLOAT("limiter.release_ms", limiter_release_ms, 10.0f, 500.0f, nullptr),  /* deprecated alias of limiter.release */
    PARAM_FLOAT("limiter.threshold", limiter_threshold, -24.0f, 0.0f, nullptr),
    PARAM_BOOL("limiter.link", limiter_link, nullptr),
    PARAM_BOOL("limiter.lookahead", limiter_lookahead, nullptr),
    PARAM_CUSTOM_GET_ONLY("gr.limiter", get_gr_limiter),
    PARAM_CUSTOM_GET_ONLY("gr.comp", get_gr_comp),
    PARAM_CUSTOM_GET_ONLY("gr.gate", get_gr_gate),
    PARAM_CUSTOM_GET_ONLY("gr.dyneq", get_gr_dyneq),
    PARAM_CUSTOM_GET_ONLY("gr.dyneq.low", get_gr_dyneq_b1),  /* deprecated alias of gr.dyneq.b1 */
    PARAM_CUSTOM_GET_ONLY("gr.dyneq.mid", get_gr_dyneq_b2),  /* deprecated alias of gr.dyneq.b2 */
    PARAM_CUSTOM_GET_ONLY("gr.dyneq.high", get_gr_dyneq_b3),  /* deprecated alias of gr.dyneq.b3 */
    PARAM_CUSTOM_GET_ONLY("gr.dyneq.b1", get_gr_dyneq_b1),
    PARAM_CUSTOM_GET_ONLY("gr.dyneq.b2", get_gr_dyneq_b2),
    PARAM_CUSTOM_GET_ONLY("gr.dyneq.b3", get_gr_dyneq_b3),
    PARAM_CUSTOM("channels.count", set_channels_count, get_channels_count),
    PARAM_CUSTOM("channels.mode", set_channels_mode, get_channels_mode),
    /* WP0 脚手架：channels.count 的自动/手动模式状态载体（纯状态）。 */
    PARAM_INT("channels.countMode", channels_count_mode, 0, 1, nullptr),
    /* [channels.upmix_fill] 矩阵上混回填策略：1=铺满未使用声道，
     * 0=仅回填有源的声道（严格零判定 + ~250ms 保持）。
     * 出厂默认 0（2026-11-07）：未使用声道保持静默。 */
    PARAM_BOOL("channels.upmix_fill", upmix_fill, nullptr),
    PARAM_CUSTOM("gate.maxIrSeconds", set_gate_max_ir_seconds, get_gate_max_ir_seconds),
    PARAM_CUSTOM("gate.maxFileMb", set_gate_max_file_mb, get_gate_max_file_mb),
    PARAM_CUSTOM("viz.fftSize", set_viz_fft_size, get_viz_fft_size),
    PARAM_CUSTOM("mode.latency", set_mode_latency, get_mode_latency),
    /* BUG-S01：输出目标（0=auto/旧行为、1=耳机、2=扬声器）追加在自定义
     * 数值段末尾（全部既有自定义数值项之后），保持 APO 参数块存量序号
     * 与块偏移不移位。 */
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.output", spatial_output,
                                  ParamType::kInt32, set_spatial_output),
    /* Phase 1（2026-12-17）：头部 6DoF 的俯仰/侧倾与虚拟源距离；同样
     * 追加在数值段末尾，保持存量序号不移位。 */
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.headpitch", spatial_headpitch,
                                  ParamType::kFloat, set_spatial_headpitch),
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.headroll", spatial_headroll,
                                  ParamType::kFloat, set_spatial_headroll),
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.distance", spatial_distance,
                                  ParamType::kFloat, set_spatial_distance),
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.late_send", spatial_late_send,
                                  ParamType::kFloat, set_spatial_late_send),
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.hrtf", spatial_hrtf,
                                  ParamType::kBool, set_spatial_hrtf),
    PARAM_CUSTOM_SET_STANDARD_GET("channels.layout", channels_layout,
                                  ParamType::kInt32, set_channels_layout),
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.motion", spatial_motion,
                                  ParamType::kInt32, set_spatial_motion),
    PARAM_CUSTOM_SET_STANDARD_GET("spatial.motion_speed", spatial_motion_speed,
                                  ParamType::kFloat, set_spatial_motion_speed),
    PARAM_CUSTOM_SET_ONLY("graph.order", set_graph_order),
    PARAM_CUSTOM_GET_ONLY("graph.effects", get_graph_effects),
};

#undef PARAM_FLOAT
#undef PARAM_INT
#undef PARAM_BOOL
#undef PARAM_CUSTOM
#undef PARAM_CUSTOM_SET_ONLY
#undef PARAM_CUSTOM_GET_ONLY
#undef PARAM_CUSTOM_SET_STANDARD_GET

/* ========================================================================= */
/*                          O(1) 哈希快速查找                                 */
/* ========================================================================= */

inline const EngineParamDesc* find_param_desc(std::string_view id) {
    static const auto& param_map = []() {
        std::unordered_map<std::string_view, const EngineParamDesc*> m;
        m.reserve(sizeof(kEngineParamTable) / sizeof(kEngineParamTable[0]));
        for (const auto& desc : kEngineParamTable) {
            m[desc.id] = &desc;
        }
        return m;
    }();
    auto it = param_map.find(id);
    return (it != param_map.end()) ? it->second : nullptr;
}
