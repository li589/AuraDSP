/* P2 split: moved verbatim from auradsp_engine.cpp (pure move, no logic change). */
#include "engine_internal.h"



/* 心理声学低音（MaxxBass 路线）：谐波带 = LP(cutoff) − LP(subfreq)，
 * 对该频带做 tanh 谐波合成后按量混回。小单元放不出 40Hz 基频，
 * 但 80/120Hz 谐波让大脑"听见"低音。位置：bassmono 后（单声道低频
 * 上直接合成，相位一致）、vendor 之前（谐波随后被 vendor bass 一起
 * 提升，心理效应更强）。
 * RT 安全：2×one-pole + tanhf 逐采样，无分配无锁；状态 denormal 归零。
 *
 * R-G04-2（2026-12-01）：状态改逐声道（psy_lp/psy_sub/psycho_os/
 * psycho_dry 均 [kMxMaxChannels]），立体声与离散 MC 共用同一逐声
 * 道实现——立体声入口即 stride=2、nch=2 的特例，逐样本算术与旧
 * L/R 标量版恒等。MC 路径不再只抽 FL/FR：C/LFE/SL/SR/BL/BR 各自
 * 独立合成，声道间零串扰（状态与样本均不跨声道）。 */
static void psycho_run(auradsp_handle h, float* io, int frames,
                       int stride, int nch) {
    float amount = h->p.bass_harmonics.load(std::memory_order_relaxed);
    if (amount < 0.0f) amount = 0.0f; if (amount > 1.0f) amount = 1.0f;
    float blend = h->p.bass_harmonicblend.load(std::memory_order_relaxed);
    if (blend < 0.0f) blend = 0.0f; if (blend > 1.0f) blend = 1.0f;
    if (amount == 0.0f || blend == 0.0f) {
        if (!h->psycho_zero_active) {
            for (int c = 0; c < kMxMaxChannels; ++c) {
                h->psy_lp[c] = 0.0f;
                h->psy_sub[c] = 0.0f;
                h->psycho_os[c].reset();
                for (int i = 0; i < 32; ++i) h->psycho_dry[c][i] = 0.0f;
                h->psycho_dry_pos[c] = 0;
            }
            h->psycho_zero_active = true;
        }
        return;
    }
    h->psycho_zero_active = false;
    float sub = h->p.bass_subfreq.load(std::memory_order_relaxed);
    if (sub < 10.0f) sub = 10.0f; if (sub > 40.0f) sub = 40.0f;
    float fc = h->p.bass_cutoff_f.load(std::memory_order_relaxed);
    if (fc < 30.0f) fc = 30.0f; if (fc > 300.0f) fc = 300.0f;
    if (sub >= fc) sub = fc * 0.5f;
    /* [PATCHED-AuraDSP P-029] 自研链在 ASRC 之外、处理设备率样本，系数须用 h->sample_rate（旧用工作率 jdsp.fs，96k 下 2 倍错位） */
    const float fs = (float)h->sample_rate;
    if (fs <= 0.0f) return;
    const float aC = 1.0f - expf(-2.0f * 3.14159265358979f * fc / fs);
    const float aS = 1.0f - expf(-2.0f * 3.14159265358979f * sub / fs);
    const float k = amount * blend;
    const bool os = h->p.bass_oversample.load(std::memory_order_relaxed) != 0;
    for (int c = 0; c < nch; ++c) {
        float cut = h->psy_lp[c];
        float subS = h->psy_sub[c];
        int dryPos = h->psycho_dry_pos[c];
        for (int i = 0; i < frames; ++i) {
            const float x = io[i * stride + c];
            dryPos = (dryPos + 1) & 31;
            const float dry = os ? h->psycho_dry[c][(dryPos + 32 - auradsp::HalfbandOversampler2x::kLatencySamples) & 31] : x;
            h->psycho_dry[c][dryPos] = x;
            cut += aC * (x - cut);
            subS += aS * (x - subS);
            const float band = cut - subS;
            float harm;
            if (os) {
                harm = h->psycho_os[c].process_sample(band, [](float v) { return tanhf(v * 2.5f) * 0.6f; });
            } else {
                harm = tanhf(band * 2.5f) * 0.6f;
            }
            io[i * stride + c] = dry + k * harm;
        }
        h->psycho_dry_pos[c] = dryPos;
        h->psy_lp[c] = (fabsf(cut) < 1e-18f) ? 0.0f : cut;
        h->psy_sub[c] = (fabsf(subS) < 1e-18f) ? 0.0f : subS;
    }
}

void basspsycho_process(auradsp_handle h, float* io, int frames) {
    psycho_run(h, io, frames, 2, 2);
}

void basspsycho_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || ch <= 0 || frames <= 0) return;
    const int nch = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    psycho_run(h, io, frames, ch, nch);
}
