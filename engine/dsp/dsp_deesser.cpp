/* dsp_deesser.cpp — 齿音消除（独立效果器；2026-12-18 从 dsp_gate.cpp 拆出）
 *
 * 位置：前置整形段 filter 之后、噪声门之前（engine_chain.cpp 双链同序）。
 * 算法：one-pole 低通取低频，`x - lp` 得高频（齿音）分量；对高频包络
 * 超阈值部分做动态衰减，低频/中频直通。侧链包络 ~2ms，阈值可调
 * （deesser.threshold，dBFS，默认 -26 ≈ 原固定 0.05 线性阈值）。
 * 独立后不再依赖 gate.enable / gate.channels：stereo 与离散 MC 两条路径
 * 同样尊重 deesser.channels 掩码（RV22-ENG-06），掩码外声道样本与状态
 * 均不触碰、直通；stereo 双声道激活时包络联动（防声像漂移），单声道
 * 激活时包络只看该声道。
 * RT 安全：每块一次 expf + 逐样本乘加/absf，无分配无锁；状态 RT 独占。
 * 状态字段：h->deesser_lp[]（低通状态）与 h->deesser_env[]（包络）；
 * reset_channel_state_rt() 在拓扑变更时清零。 */
#include "engine_internal.h"

static constexpr float kDsEnvMs = 2.0f;              /* 侧链包络时间常数 */

/* L-8（2026-12-22）：dBFS → 线性阈值；块首一次换算，RT 逐样本不重复 powf。
 * [RV22 B-09] 默认 -26dB=0.050119，与旧硬编码 0.05 差 +0.24%（0.021dB），
 * 已知可接受漂移，不按逐样本 golden 等价。 */
static inline float deesser_threshold_linear(const auradsp_handle h) {
    float db = h->p.deesser_threshold.load(std::memory_order_relaxed);
    if (!(db >= -48.0f && db <= -6.0f)) {
        db = (db < -48.0f) ? -48.0f : (db > -6.0f ? -6.0f : -26.0f);
    }
    return powf(10.0f, db / 20.0f);
}

/* RV22-ENG-07：状态 NaN 永久污染防护（同 shelf RV18-ENG-27 型）。
 * lp/env 是 IIR 状态：一块 Inf/NaN 输入（上游插件/脚本）即令 lp=NaN，
 * 此后 hi=x-lp 与输出恒 NaN、永不自愈。防护三层，RT 零分配零锁：
 * ① 状态载入时非有限清零；② 逐样本输入非有限按 0 处理（本样本输出
 * 有限衰减而非 NaN 扩散）；③ 状态写回时非有限清零（兜底极端增益下
 * 的溢出）。参数钳位同改 NaN 安全式（NaN 频率/量直达系数亦污染）。 */
static inline float deesser_finite_or_zero(float v) {
    return std::isfinite(v) ? v : 0.0f;
}
static inline float deesser_store_state(float v) {
    return (fabsf(v) < 1e-18f || !std::isfinite(v)) ? 0.0f : v;
}

void deesser_process(auradsp_handle h, float* io, int frames) {
    if (!h || !io || frames <= 0) return;
    const float fs = (float)h->sample_rate;
    if (!(fs > 0.0f)) return;

    /* RV22-ENG-06：stereo 路径尊重 deesser.channels（bit0=L、bit1=R），
     * 与 MC 路径同口径；旧实现无条件处理双声道，UI 掩码在立体声链
     * 静默失效。掩码变化时 set_deesser_channels 已请求 RT 状态复位，
     * 故单声道激活共用 env[0] 不会带入另一声道的旧包络。 */
    const uint32_t mask = (uint32_t)h->p.deesser_channels.load(std::memory_order_relaxed);
    const bool actL = (mask & 1u) != 0;
    const bool actR = (mask & 2u) != 0;
    if (!actL && !actR) return;

    float df = h->p.deesser_freq.load(std::memory_order_relaxed);
    if (!(df >= 2000.0f)) df = 2000.0f; if (df > 10000.0f) df = 10000.0f;
    float da = h->p.deesser_amount.load(std::memory_order_relaxed);
    if (!(da >= 0.0f)) da = 0.0f; if (da > 1.0f) da = 1.0f;
    const float dsThreshold = deesser_threshold_linear(h);

    const float bpa = (float)exp(-2.0 * 3.14159265358979323846 * (double)df / (double)fs);
    const float dsBeta = 1.0f - (float)exp(-1.0 / ((double)kDsEnvMs * 0.001 * (double)fs));

    float lpL = deesser_finite_or_zero(h->deesser_lp[0]);
    float lpR = deesser_finite_or_zero(h->deesser_lp[1]);
    float dsE = deesser_finite_or_zero(h->deesser_env[0]);
    /* 包络只统计激活声道：双激活与旧行为逐值相同（0.5 均值），
     * 单激活时被掩声道的高频能量不许驱动另一声道的衰减。 */
    const float invActive = (actL && actR) ? 0.5f : 1.0f;

    for (int i = 0; i < frames; ++i) {
        float xL = 0.0f, xR = 0.0f, hiL = 0.0f, hiR = 0.0f;
        if (actL) {
            xL = deesser_finite_or_zero(io[i * 2]);
            lpL += (1.0f - bpa) * (xL - lpL);
            hiL = xL - lpL;
        }
        if (actR) {
            xR = deesser_finite_or_zero(io[i * 2 + 1]);
            lpR += (1.0f - bpa) * (xR - lpR);
            hiR = xR - lpR;
        }
        const float ds_in = invActive * (fabsf(hiL) + fabsf(hiR));
        dsE += (ds_in - dsE) * dsBeta;
        float over = (dsE > dsThreshold) ? (dsE - dsThreshold) / (dsE + 1e-6f) : 0.0f;
        if (over > 1.0f) over = 1.0f;
        const float dg = 1.0f - da * over;
        if (actL) io[i * 2]     = (xL - hiL) + dg * hiL;
        if (actR) io[i * 2 + 1] = (xR - hiR) + dg * hiR;
    }

    if (actL) h->deesser_lp[0] = deesser_store_state(lpL);
    if (actR) h->deesser_lp[1] = deesser_store_state(lpR);
    h->deesser_env[0] = deesser_store_state(dsE);
}

void deesser_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || !io || frames <= 0 || ch <= 0) return;
    const float fs = (float)h->sample_rate;
    if (!(fs > 0.0f)) return;

    float df = h->p.deesser_freq.load(std::memory_order_relaxed);
    if (!(df >= 2000.0f)) df = 2000.0f; if (df > 10000.0f) df = 10000.0f;
    float da = h->p.deesser_amount.load(std::memory_order_relaxed);
    if (!(da >= 0.0f)) da = 0.0f; if (da > 1.0f) da = 1.0f;
    const float dsThreshold = deesser_threshold_linear(h);

    const float bpa = (float)exp(-2.0 * 3.14159265358979323846 * (double)df / (double)fs);
    const float dsBeta = 1.0f - (float)exp(-1.0 / ((double)kDsEnvMs * 0.001 * (double)fs));

    const uint32_t mask = (uint32_t)h->p.deesser_channels.load(std::memory_order_relaxed);
    const int max_c = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    if ((mask & ((1u << max_c) - 1u)) == 0) return;
    for (int c = 0; c < max_c; ++c) {
        if (!(mask & (1u << c))) continue;
        float lp = deesser_finite_or_zero(h->deesser_lp[c]);
        float dsE = deesser_finite_or_zero(h->deesser_env[c]);
        for (int i = 0; i < frames; ++i) {
            const float x = deesser_finite_or_zero(io[i * ch + c]);
            lp += (1.0f - bpa) * (x - lp);
            const float hi = x - lp;
            dsE += (fabsf(hi) - dsE) * dsBeta;
            float over = (dsE > dsThreshold) ? (dsE - dsThreshold) / (dsE + 1e-6f) : 0.0f;
            if (over > 1.0f) over = 1.0f;
            const float dg = 1.0f - da * over;
            io[i * ch + c] = (x - hi) + dg * hi;
        }
        h->deesser_lp[c] = deesser_store_state(lp);
        h->deesser_env[c] = deesser_store_state(dsE);
    }
}
