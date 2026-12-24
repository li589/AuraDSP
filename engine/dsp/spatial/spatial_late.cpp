// spatial_late.cpp — 4 线 Hadamard FDN 双耳晚期混响（Phase 1c）
//
// 结构：4 条带独立延迟的反馈延迟线 + 每线一阶高频阻尼 + 正交 Hadamard
// 反馈矩阵；左右耳取不同 Hadamard 行做去相关输出。固定数组、无分配/锁/
// IO；延迟长度按采样率缩放并截到 kSpatLateMax-1。
#include "dsp/spatial/spatial_late.h"

#include <cmath>
#include <cstddef>

#include "dsp/spatial/spatial_math.h"

/* [L-22 2026-12-22] 哨兵：4×8192×4B = 128 KiB，改常量/字段时编译期报错。 */
static_assert(offsetof(auradsp_handle_s, spat_late_pos) -
                  offsetof(auradsp_handle_s, spat_late_buf) ==
              auradsp_handle_s::kSpatLateLines *
                      auradsp_handle_s::kSpatLateMax * sizeof(float),
              "spat_late_buf must stay 128 KiB");

namespace {
// 4 线延迟（ms）：互质、跨度适中；192k 下最长 43ms=8256，截到 8191。
constexpr float kLateDelayMs[auradsp_handle_s::kSpatLateLines] = {
    23.0f, 29.0f, 37.0f, 43.0f};
constexpr float kLateFeedback = 0.70f;  // RT60 约 0.4–0.5s（配合阻尼）
constexpr float kLateDampHz = 6000.0f;

inline float hadamard4(int i, int j) {
    const int bits = (i & j) & 0x3;
    // 4 阶 Hadamard 的 (i,j) 符号 = (-1)^{popcount(i&j)}。
    const int ones = ((bits >> 1) & 1) + (bits & 1);
    return (ones & 1) ? -1.0f : 1.0f;
}
}  // namespace

void spatial_late_reset(auradsp_handle h) {
    if (!h) return;
    /* [PATCHED-AuraDSP P-124] RV18-ENG-17：只清实际使用的延迟长度（与
     * spatial_late_prepare 同式），不再每次拓扑复位整片清 4×8192 浮点。
     * 写入位置恒在 [0, len) 内（pos 从 0 起、到 len 回绕），旧数据不会
     * 落在 len 之外。 */
    const float fs = h->sample_rate > 0.0f ? (float)h->sample_rate : 48000.0f;
    for (int i = 0; i < auradsp_handle_s::kSpatLateLines; ++i) {
        int n = (int)(kLateDelayMs[i] * fs / 1000.0f + 0.5f);
        if (n < 8) n = 8;
        if (n >= auradsp_handle_s::kSpatLateMax)
            n = auradsp_handle_s::kSpatLateMax - 1;
        for (int k = 0; k < n; ++k)
            h->spat_late_buf[i][k] = 0.0f;
        h->spat_late_pos[i] = 0;
        h->spat_late_lp[i] = 0.0f;
    }
}

void spatial_late_prepare(float fs, float send, SpatialLateCtx* ctx) {
    if (!ctx) return;
    send = spat_clampf(send, 0.0f, 1.0f);
    for (int i = 0; i < auradsp_handle_s::kSpatLateLines; ++i) {
        int n = (int)(kLateDelayMs[i] * fs / 1000.0f + 0.5f);
        if (n < 8) n = 8;
        if (n >= auradsp_handle_s::kSpatLateMax)
            n = auradsp_handle_s::kSpatLateMax - 1;
        ctx->len[i] = n;
    }
    ctx->damp = 1.0f - expf(-2.0f * kSpatPi * kLateDampHz / fs);
    ctx->in_gain = send * 0.25f;
}

void spatial_late_process(auradsp_handle h, const SpatialLateCtx& ctx,
                          float input, float* out_l, float* out_r) {
    if (!h || !out_l || !out_r || ctx.in_gain <= 0.0f) return;
    const float outGain = 0.5f;

    // 每样本只推进一次：先读 4 线，再算双耳输出，最后写回反馈。
    float y[auradsp_handle_s::kSpatLateLines];
    for (int j = 0; j < auradsp_handle_s::kSpatLateLines; ++j) {
        const int p = h->spat_late_pos[j];
        y[j] = h->spat_late_buf[j][p];
        h->spat_late_lp[j] +=
            ctx.damp * (y[j] - h->spat_late_lp[j]);
        y[j] = h->spat_late_lp[j];
    }
    // 双耳输出：不同 Hadamard 行（第 0 行全正、第 1 行交替）。
    float l = 0.0f, r = 0.0f;
    for (int j = 0; j < auradsp_handle_s::kSpatLateLines; ++j) {
        l += y[j] * hadamard4(0, j);
        r += y[j] * hadamard4(1, j);
    }
    // 反馈：H * y，正交归一（1/2），再乘反馈增益。
    for (int j = 0; j < auradsp_handle_s::kSpatLateLines; ++j) {
        float fb = 0.0f;
        for (int k = 0; k < auradsp_handle_s::kSpatLateLines; ++k)
            fb += hadamard4(j, k) * y[k];
        fb = fb * 0.5f * kLateFeedback + ctx.in_gain * input;
        const int p = h->spat_late_pos[j];
        h->spat_late_buf[j][p] = fb;
        if (++h->spat_late_pos[j] >= ctx.len[j])
            h->spat_late_pos[j] = 0;
    }
    *out_l += l * outGain;
    *out_r += r * outGain;
}
