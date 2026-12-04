/* P2 split: moved verbatim from auradsp_engine.cpp (pure move, no logic change). */
#include "engine_internal.h"



/* 激励器（XHiFi 式高频修复）：HPF 取高频成分 → tanh 生成谐波 → 按量混回。
 * 位置：Haas 后 / 离散 MC 混响前——vendor 内部 EQ/tube 拆不出来，谐波不进
 * tube 保暖声不糊；进 room 前加，房间带一点 shimmer（立体声混响已在 vendor 段）。
 * tanh 整形本想复用 tube 链路，但 tube 的 waveshaper 在 vendor 内部
 * （VacuumTube*），引擎侧无原生共用函数——此处用标准 tanhf，drive 固
 * 定 2.0 不暴露；输出天然限幅 ±0.5×amount，amount=1 也不刺耳。
 * RT 安全：one-pole + tanhf 逐采样，无分配无锁；状态每块 denormal 归零。 */
void exciter_process(auradsp_handle h, float* io, int frames) {
    float fc = h->p.exciter_hifreq.load(std::memory_order_relaxed);
    if (fc < 3000.0f) fc = 3000.0f; if (fc > 10000.0f) fc = 10000.0f;
    float amount = h->p.exciter_amount.load(std::memory_order_relaxed);
    if (amount < 0.0f) amount = 0.0f; if (amount > 1.0f) amount = 1.0f;
    if (amount == 0.0f) {
        if (!h->exc_zero_active) {
            for (int c = 0; c < 2; ++c) {
                h->exc_lp[c] = 0.0f;
                h->exc_os[c].reset();
                for (int i = 0; i < 32; ++i) h->exc_dry[c][i] = 0.0f;
                h->exc_dry_pos[c] = 0;
                h->exc_even_dc[c] = 0.0f;
            }
            h->exc_zero_active = true;
        }
        return;
    }
    h->exc_zero_active = false;
    /* [PATCHED-AuraDSP P-029] 自研链在 ASRC 之外、处理设备率样本，系数须用 h->sample_rate（旧用工作率 jdsp.fs，96k 下 2 倍错位） */
    const float fs = (float)h->sample_rate;
    if (fs <= 0.0f) return;
    const float a = expf(-2.0f * 3.14159265358979f * fc / fs);
    const bool os = h->p.exciter_oversample.load(std::memory_order_relaxed) != 0;
    /* R-G04-1 偶次谐波：偶次项 = (hi² − DC跟踪) × 0.5（偶函数，去
     * 直流后只剩偶次谐波），按 even 线性混入奇次 harm。even=0 时
     * 该项恒乘 0，输出与旧 tanh 路径逐样本一致（DC 状态照常推进
     * 但不进输出）。DC 跟踪 ~20Hz 一极点，逐声道状态。 */
    float even = h->p.exciter_even.load(std::memory_order_relaxed);
    if (even < 0.0f) even = 0.0f; if (even > 1.0f) even = 1.0f;
    const float dcA = 1.0f - expf(-2.0f * 3.14159265358979f * 20.0f / fs);
    float lpL = h->exc_lp[0], lpR = h->exc_lp[1];
    float dcL = h->exc_even_dc[0], dcR = h->exc_even_dc[1];
    int dryPosL = h->exc_dry_pos[0], dryPosR = h->exc_dry_pos[1];
    for (int i = 0; i < frames; ++i) {
        const float xL = io[i * 2], xR = io[i * 2 + 1];
        dryPosL = (dryPosL + 1) & 31;
        dryPosR = (dryPosR + 1) & 31;
        const float dryL = os ? h->exc_dry[0][(dryPosL + 32 - auradsp::HalfbandOversampler2x::kLatencySamples) & 31] : xL;
        const float dryR = os ? h->exc_dry[1][(dryPosR + 32 - auradsp::HalfbandOversampler2x::kLatencySamples) & 31] : xR;
        h->exc_dry[0][dryPosL] = xL;
        h->exc_dry[1][dryPosR] = xR;
        lpL += (1.0f - a) * (xL - lpL);
        lpR += (1.0f - a) * (xR - lpR);
        const float hiL = xL - lpL;
        const float hiR = xR - lpR;
        const float vvL = hiL * hiL, vvR = hiR * hiR;
        dcL += dcA * (vvL - dcL);
        dcR += dcA * (vvR - dcR);
        const float evL = (vvL - dcL) * 0.5f, evR = (vvR - dcR) * 0.5f;
        float harmL, harmR;
        if (os) {
            harmL = h->exc_os[0].process_sample(hiL, [](float v) { return tanhf(v * 2.0f) * 0.5f; });
            harmR = h->exc_os[1].process_sample(hiR, [](float v) { return tanhf(v * 2.0f) * 0.5f; });
        } else {
            harmL = tanhf(hiL * 2.0f) * 0.5f;
            harmR = tanhf(hiR * 2.0f) * 0.5f;
        }
        io[i * 2]     = dryL + amount * (harmL + even * evL);
        io[i * 2 + 1] = dryR + amount * (harmR + even * evR);
    }
    h->exc_dry_pos[0] = dryPosL;
    h->exc_dry_pos[1] = dryPosR;
    h->exc_lp[0] = (fabsf(lpL) < 1e-18f) ? 0.0f : lpL;
    h->exc_lp[1] = (fabsf(lpR) < 1e-18f) ? 0.0f : lpR;
    h->exc_even_dc[0] = (fabsf(dcL) < 1e-18f) ? 0.0f : dcL;
    h->exc_even_dc[1] = (fabsf(dcR) < 1e-18f) ? 0.0f : dcR;
}


void exciter_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || ch <= 0 || frames <= 0) return;
    float amount = h->p.exciter_amount.load(std::memory_order_relaxed);
    if (amount < 0.0f) amount = 0.0f; if (amount > 1.0f) amount = 1.0f;
    if (amount == 0.0f) {
        if (!h->exc_zero_active) {
            for (int c = 0; c < kMxMaxChannels; ++c) {
                h->exc_lp[c] = 0.0f;
                h->exc_os[c].reset();
                for (int i = 0; i < 32; ++i) h->exc_dry[c][i] = 0.0f;
                h->exc_dry_pos[c] = 0;
                h->exc_even_dc[c] = 0.0f;
            }
            h->exc_zero_active = true;
        }
        return;
    }
    h->exc_zero_active = false;
    const uint32_t mask = (uint32_t)h->p.exciter_channels.load(std::memory_order_relaxed);
    const int max_c = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    if ((mask & ((1u << max_c) - 1u)) == 0) return;

    float fc = h->p.exciter_hifreq.load(std::memory_order_relaxed);
    if (fc < 3000.0f) fc = 3000.0f; if (fc > 10000.0f) fc = 10000.0f;
    const float fs = (float)h->sample_rate;
    if (fs <= 0.0f) return;
    const float a = expf(-2.0f * 3.14159265358979f * fc / fs);
    const bool os = h->p.exciter_oversample.load(std::memory_order_relaxed) != 0;
    /* R-G04-1：偶次项与立体声路径同口径（见 exciter_process）。 */
    float even = h->p.exciter_even.load(std::memory_order_relaxed);
    if (even < 0.0f) even = 0.0f; if (even > 1.0f) even = 1.0f;
    const float dcA = 1.0f - expf(-2.0f * 3.14159265358979f * 20.0f / fs);

    for (int c = 0; c < max_c; ++c) {
        if (!(mask & (1u << c))) continue;
        float lp = h->exc_lp[c];
        float dc = h->exc_even_dc[c];
        int dryPos = h->exc_dry_pos[c];
        for (int i = 0; i < frames; ++i) {
            const float x = io[i * ch + c];
            dryPos = (dryPos + 1) & 31;
            const float dry = os ? h->exc_dry[c][(dryPos + 32 - auradsp::HalfbandOversampler2x::kLatencySamples) & 31] : x;
            h->exc_dry[c][dryPos] = x;
            lp += (1.0f - a) * (x - lp);
            const float hi = x - lp;
            const float vv = hi * hi;
            dc += dcA * (vv - dc);
            const float ev = (vv - dc) * 0.5f;
            float harm;
            if (os) {
                harm = h->exc_os[c].process_sample(hi, [](float v) { return tanhf(v * 2.0f) * 0.5f; });
            } else {
                harm = tanhf(hi * 2.0f) * 0.5f;
            }
            io[i * ch + c] = dry + amount * (harm + even * ev);
        }
        h->exc_dry_pos[c] = dryPos;
        h->exc_lp[c] = (fabsf(lp) < 1e-18f) ? 0.0f : lp;
        h->exc_even_dc[c] = (fabsf(dc) < 1e-18f) ? 0.0f : dc;
    }
}

