/* P2 split: moved verbatim from auradsp_engine.cpp (pure move, no logic change). */
#include "engine_internal.h"



/* Haas 差分环绕（延迟 D 的那一侧由 haas.side 决定 + 干湿混合，另一侧恒直通
 * 保单声道兼容）。位置：Stage 2 后 / 离散 MC 混响前——vendor 内部展宽拆不出来，
 * vendor 出口是能挂的最晚空间点（立体声混响已在 vendor 段内完成）。
 * RT 安全：纯延迟线，无分配无锁；mix=0 时仍持续录制延迟环，
 * 避免开轮瞬间爆出陈旧音频。 */
void haas_process(auradsp_handle h, float* io, int frames) {
    const int ringLen = h->haas_ring_len;
    if (!h->haas_ring || ringLen <= 1) return;
    float dms = h->p.haas_delay_ms.load(std::memory_order_relaxed);
    if (dms < 0.0f) dms = 0.0f; if (dms > 25.0f) dms = 25.0f;
    float mix = h->p.haas_mix.load(std::memory_order_relaxed);
    if (mix < 0.0f) mix = 0.0f; if (mix > 1.0f) mix = 1.0f;
    /* 延迟侧：0=右 1=左（Viper 差分环绕同款偏好开关） */
    const int dc = (h->p.haas_side.load(std::memory_order_relaxed) == 1) ? 0 : 1;
    /* [PATCHED-AuraDSP P-029] 自研链在 ASRC 之外、处理设备率样本，系数须用 h->sample_rate（旧用工作率 jdsp.fs，96k 下 2 倍错位） */
    const float fs = (float)h->sample_rate;
    float target = (fs > 0.0f) ? (dms * 0.001f * fs) : 0.0f;
    const float max_delay = (float)(ringLen - 2);
    if (target > max_delay) target = max_delay;
    float delaySm = h->haas_delay_sm;
    if (!h->haas_delay_init) delaySm = target;
    const float delayAlpha = (fs > 0.0f) ? expf(-1.0f / (0.020f * fs)) : 0.0f;
    const float dry = 1.0f - mix;
    float* ringL = h->haas_ring;
    float* ringR = h->haas_ring + ringLen;
    int pos = h->haas_pos;
    for (int i = 0; i < frames; ++i) {
        delaySm += (target - delaySm) * (1.0f - delayAlpha);
        const int d_int = (int)delaySm;
        const float frac = delaySm - (float)d_int;
        const float xL = io[i * 2], xR = io[i * 2 + 1];
        ringL[pos] = xL;
        ringR[pos] = xR;
        int r0 = pos - d_int;
        if (r0 < 0) r0 += ringLen;
        int r1 = r0 - 1;
        if (r1 < 0) r1 += ringLen;
        if (dc == 0) {
            const float delayed = (1.0f - frac) * ringL[r0] + frac * ringL[r1];
            io[i * 2] = xL * dry + delayed * mix;
        } else {
            const float delayed = (1.0f - frac) * ringR[r0] + frac * ringR[r1];
            io[i * 2 + 1] = xR * dry + delayed * mix;
        }
        if (++pos >= ringLen) pos = 0;
    }
    h->haas_pos = pos;
    h->haas_delay_sm = delaySm;
    h->haas_delay_init = true;
}
