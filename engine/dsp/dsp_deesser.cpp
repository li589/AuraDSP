/* dsp_deesser.cpp — 齿音消除（独立效果器；2026-12-18 从 dsp_gate.cpp 拆出）
 *
 * 位置：前置整形段 filter 之后、噪声门之前（engine_chain.cpp 双链同序）。
 * 算法：one-pole 低通取低频，`x - lp` 得高频（齿音）分量；对高频包络
 * 超阈值部分做动态衰减，低频/中频直通。侧链包络 ~2ms，阈值可调
 * （deesser.threshold，dBFS，默认 -26 ≈ 原固定 0.05 线性阈值）。
 * 独立后不再依赖 gate.enable / gate.channels：stereo 处理 L/R，离散 MC
 * 逐声道处理全部声道（与 gate 的按掩码处理解耦）。
 * RT 安全：每块一次 expf + 逐样本乘加/absf，无分配无锁；状态 RT 独占。
 * 状态字段：h->deesser_lp[]（低通状态）与 h->deesser_env[]（包络）；
 * reset_channel_state_rt() 在拓扑变更时清零。 */
#include "engine_internal.h"

static constexpr float kDsEnvMs = 2.0f;              /* 侧链包络时间常数 */

/* L-8（2026-12-22）：dBFS → 线性阈值；块首一次换算，RT 逐样本不重复 powf。 */
static inline float deesser_threshold_linear(const auradsp_handle h) {
    float db = h->p.deesser_threshold.load(std::memory_order_relaxed);
    if (!(db >= -48.0f && db <= -6.0f)) {
        db = (db < -48.0f) ? -48.0f : (db > -6.0f ? -6.0f : -26.0f);
    }
    return powf(10.0f, db / 20.0f);
}

void deesser_process(auradsp_handle h, float* io, int frames) {
    if (!h || !io || frames <= 0) return;
    const float fs = (float)h->sample_rate;
    if (fs <= 0.0f) return;

    float df = h->p.deesser_freq.load(std::memory_order_relaxed);
    if (df < 2000.0f) df = 2000.0f; if (df > 10000.0f) df = 10000.0f;
    float da = h->p.deesser_amount.load(std::memory_order_relaxed);
    if (da < 0.0f) da = 0.0f; if (da > 1.0f) da = 1.0f;
    const float dsThreshold = deesser_threshold_linear(h);

    const float bpa = (float)exp(-2.0 * 3.14159265358979323846 * (double)df / (double)fs);
    const float dsBeta = 1.0f - (float)exp(-1.0 / ((double)kDsEnvMs * 0.001 * (double)fs));

    float lpL = h->deesser_lp[0], lpR = h->deesser_lp[1];
    float dsE = h->deesser_env[0];

    for (int i = 0; i < frames; ++i) {
        const float xL = io[i * 2], xR = io[i * 2 + 1];
        lpL += (1.0f - bpa) * (xL - lpL);
        lpR += (1.0f - bpa) * (xR - lpR);
        const float hiL = xL - lpL, hiR = xR - lpR;
        const float ds_in = 0.5f * (fabsf(hiL) + fabsf(hiR));
        dsE += (ds_in - dsE) * dsBeta;
        float over = (dsE > dsThreshold) ? (dsE - dsThreshold) / (dsE + 1e-6f) : 0.0f;
        if (over > 1.0f) over = 1.0f;
        const float dg = 1.0f - da * over;
        io[i * 2]     = (xL - hiL) + dg * hiL;
        io[i * 2 + 1] = (xR - hiR) + dg * hiR;
    }

    h->deesser_lp[0] = (fabsf(lpL) < 1e-18f) ? 0.0f : lpL;
    h->deesser_lp[1] = (fabsf(lpR) < 1e-18f) ? 0.0f : lpR;
    h->deesser_env[0] = (fabsf(dsE) < 1e-18f) ? 0.0f : dsE;
}

void deesser_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || !io || frames <= 0 || ch <= 0) return;
    const float fs = (float)h->sample_rate;
    if (fs <= 0.0f) return;

    float df = h->p.deesser_freq.load(std::memory_order_relaxed);
    if (df < 2000.0f) df = 2000.0f; if (df > 10000.0f) df = 10000.0f;
    float da = h->p.deesser_amount.load(std::memory_order_relaxed);
    if (da < 0.0f) da = 0.0f; if (da > 1.0f) da = 1.0f;
    const float dsThreshold = deesser_threshold_linear(h);

    const float bpa = (float)exp(-2.0 * 3.14159265358979323846 * (double)df / (double)fs);
    const float dsBeta = 1.0f - (float)exp(-1.0 / ((double)kDsEnvMs * 0.001 * (double)fs));

    const uint32_t mask = (uint32_t)h->p.deesser_channels.load(std::memory_order_relaxed);
    const int max_c = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    if ((mask & ((1u << max_c) - 1u)) == 0) return;
    for (int c = 0; c < max_c; ++c) {
        if (!(mask & (1u << c))) continue;
        float lp = h->deesser_lp[c];
        float dsE = h->deesser_env[c];
        for (int i = 0; i < frames; ++i) {
            const float x = io[i * ch + c];
            lp += (1.0f - bpa) * (x - lp);
            const float hi = x - lp;
            dsE += (fabsf(hi) - dsE) * dsBeta;
            float over = (dsE > dsThreshold) ? (dsE - dsThreshold) / (dsE + 1e-6f) : 0.0f;
            if (over > 1.0f) over = 1.0f;
            const float dg = 1.0f - da * over;
            io[i * ch + c] = (x - hi) + dg * hi;
        }
        h->deesser_lp[c] = (fabsf(lp) < 1e-18f) ? 0.0f : lp;
        h->deesser_env[c] = (fabsf(dsE) < 1e-18f) ? 0.0f : dsE;
    }
}
