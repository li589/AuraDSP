/* P2 split: moved verbatim from auradsp_engine.cpp (pure move, no logic change). */
#include "engine_internal.h"



/* ---- M5-b 低频搁架（RBJ cookbook low-shelf，Q=0.707）----
 * RT 路径：DF2T 双声道，块首取一致系数快照；控制线程重算并发布。 */
void shelf_recalc(auradsp_handle h) {
    const double f0 = h->p.shelf_freq.load(std::memory_order_relaxed);
    const double gdb = h->p.shelf_gain.load(std::memory_order_relaxed);
    const double A = pow(10.0, gdb / 40.0);
    /* [PATCHED-AuraDSP P-029] 自研链在 ASRC 之外、处理设备率样本，系数须用 h->sample_rate（旧用工作率 jdsp.fs，96k 下 2 倍错位） */
    /* [PATCHED-AuraDSP P-125] RV18-F-08：与 filter_recalc 同兜底——采样率
     * 未就绪回落 48k、w0 钳到 0.99π，避免发布 NaN/Inf 系数。 */
    const double fs = h->sample_rate > 0.0 ? h->sample_rate : 48000.0;
    double w0 = 2.0 * 3.14159265358979 * f0 / fs;
    if (w0 > 3.14159265358979 * 0.99) w0 = 3.14159265358979 * 0.99;
    const double cw = cos(w0), sw = sin(w0);
    const double alpha = sw / (2.0 * 0.7071067811865476);
    const double sqA2a = 2.0 * sqrt(A) * alpha;
    const double b0 = A * ((A + 1) - (A - 1) * cw + sqA2a);
    const double b1 = 2.0 * A * ((A - 1) - (A + 1) * cw);
    const double b2 = A * ((A + 1) - (A - 1) * cw - sqA2a);
    const double a0 = (A + 1) + (A - 1) * cw + sqA2a;
    const double a1 = -2.0 * ((A - 1) + (A + 1) * cw);
    const double a2 = (A + 1) + (A - 1) * cw - sqA2a;
    h->shelf.coefficients.publish({b0 / a0, b1 / a0, b2 / a0,
                                   a1 / a0, a2 / a0});
}


void shelf_process(auradsp_handle h, float* io, int frames) {
    const BiquadCoefficients coefficients = h->shelf.coefficients.snapshot();
    const double b0 = coefficients.b0;
    const double b1 = coefficients.b1;
    const double b2 = coefficients.b2;
    const double a1 = coefficients.a1;
    const double a2 = coefficients.a2;
    double z1L = h->shelf.z1[0], z2L = h->shelf.z2[0];
    double z1R = h->shelf.z1[1], z2R = h->shelf.z2[1];
    for (int i = 0; i < frames; ++i) {
        const double xl = io[i * 2], xr = io[i * 2 + 1];
        const double yl = b0 * xl + z1L;
        z1L = b1 * xl - a1 * yl + z2L;
        z2L = b2 * xl - a2 * yl;
        const double yr = b0 * xr + z1R;
        z1R = b1 * xr - a1 * yr + z2R;
        z2R = b2 * xr - a2 * yr;
        io[i * 2] = (float)yl;
        io[i * 2 + 1] = (float)yr;
    }
    /* 截断次正常数 (subnormal float)，防止静音时 CPU 陷入微码陷阱 */
    if (fabs(z1L) < 1e-15) z1L = 0.0;
    if (fabs(z2L) < 1e-15) z2L = 0.0;
    if (fabs(z1R) < 1e-15) z1R = 0.0;
    if (fabs(z2R) < 1e-15) z2R = 0.0;
    /* RV18-ENG-27（2026-12-21）：shelf 在 gain==0 时也恒处理（单位滤波，
     * F-03），上游插件一块 Inf/NaN 会污染 z1/z2；fabs(NaN) < 1e-15 为假，
     * 此后每个样本 y = b0*x + z1 都是 NaN，永不自愈。块末有限性检查清零：
     * 本块输出由链尾守卫处理，下一块恢复有限。 */
    if (!std::isfinite(z1L)) z1L = 0.0;
    if (!std::isfinite(z2L)) z2L = 0.0;
    if (!std::isfinite(z1R)) z1R = 0.0;
    if (!std::isfinite(z2R)) z2R = 0.0;
    h->shelf.z1[0] = z1L; h->shelf.z2[0] = z2L;
    h->shelf.z1[1] = z1R; h->shelf.z2[1] = z2R;
}


void shelf_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || ch <= 0 || frames <= 0) return;
    const uint32_t mask = (uint32_t)h->p.shelf_channels.load(std::memory_order_relaxed);
    /* ENG-16: clamp before shifting; (1u << ch) is UB for ch >= 32.
     * Channels past the mask width have no mask bit and stay untouched
     * (row stride remains the caller's ch). */
    const int mask_ch = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    if ((mask & ((1u << mask_ch) - 1u)) == 0) return;

    const BiquadCoefficients coefficients = h->shelf.coefficients.snapshot();
    const double b0 = coefficients.b0;
    const double b1 = coefficients.b1;
    const double b2 = coefficients.b2;
    const double a1 = coefficients.a1;
    const double a2 = coefficients.a2;

    const int max_c = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    for (int c = 0; c < max_c; ++c) {
        if (!(mask & (1u << c))) continue;
        double z1 = h->shelf.z1[c], z2 = h->shelf.z2[c];
        for (int i = 0; i < frames; ++i) {
            const double x = io[i * ch + c];
            const double y = b0 * x + z1;
            z1 = b1 * x - a1 * y + z2;
            z2 = b2 * x - a2 * y;
            io[i * ch + c] = (float)y;
        }
        if (fabs(z1) < 1e-15) z1 = 0.0;
        if (fabs(z2) < 1e-15) z2 = 0.0;
        if (!std::isfinite(z1)) z1 = 0.0; /* RV18-ENG-27，见 shelf_process */
        if (!std::isfinite(z2)) z2 = 0.0;
        h->shelf.z1[c] = z1;
        h->shelf.z2[c] = z2;
    }
}

