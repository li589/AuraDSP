/* P2 split: moved verbatim from auradsp_engine.cpp (pure move, no logic change). */
#include "engine_internal.h"

#include <cmath>

/* ---- 全参数动态EQ（3 段：Low shelf / Mid bell / High shelf）----
 * 位置：vendor 链前（shelf 之后），pre-vendor 音色修整。
 * 架构：每段静态 Shelf/Bell 与动态衰减 Shelf/Bell 双路径交叉淡化；
 *   检波：标准声道对共享 BPF 峰值包络，超阈后提高动态衰减路径权重。
 * RT 安全：每块现算系数，逐采样纯乘加，无分配无锁；状态 RT 独占。 */

namespace {

constexpr double kDyneqPi = 3.14159265358979;

/* RBJ bell 系数（归一化，a0=1）。 */
inline void rbj_bell(double f0, double fs, double q, double gdb,
                     double& b0, double& b1, double& b2, double& a1, double& a2) {    if (!std::isfinite(gdb)) gdb = 0.0; /* [RV22 B-13] */
    const double A = pow(10.0, gdb / 40.0);
    const double w0 = 2.0 * kDyneqPi * f0 / fs;
    const double cw = cos(w0), sw = sin(w0);
    const double alpha = sw / (2.0 * q);
    const double a0 = 1.0 + alpha / A;
    b0 = (1.0 + alpha * A) / a0;
    b1 = (-2.0 * cw) / a0;
    b2 = (1.0 - alpha * A) / a0;
    a1 = (-2.0 * cw) / a0;
    a2 = (1.0 - alpha / A) / a0;
}

/* RBJ bandpass 系数（constant 0dB peak gain；检波专用，真带外抑制）。
 * 注意不能用 0dB bell 做检波——bell 全频皆通，带外照样触发（wrong-band 实测抓回）。 */
inline void rbj_bpf(double f0, double fs, double q,
                    double& b0, double& b1, double& b2, double& a1, double& a2) {
    const double w0 = 2.0 * kDyneqPi * f0 / fs;
    const double cw = cos(w0), sw = sin(w0);
    const double alpha = sw / (2.0 * q);
    const double a0 = 1.0 + alpha;
    b0 = alpha / a0;
    b1 = 0.0;
    b2 = -alpha / a0;
    a1 = (-2.0 * cw) / a0;
    a2 = (1.0 - alpha) / a0;
}

/* RBJ low-shelf 系数（S = 斜率，用 Q 代入并钳位）。 */
inline void rbj_lshelf(double f0, double fs, double s, double gdb,
                       double& b0, double& b1, double& b2, double& a1, double& a2) {
    if (!std::isfinite(gdb)) gdb = 0.0; /* [RV22 B-13] */
    const double A = pow(10.0, gdb / 40.0);
    const double w0 = 2.0 * kDyneqPi * f0 / fs;
    const double cw = cos(w0), sw = sin(w0);
    /* 复核（2026-12-17）：RBJ 斜率的被开方数在 A 远离 1 且 s>1 时可为负
     * （q=2.0、range=24、gain=0 → -0.116），sqrt(负) 产生 NaN，整条链输出
     * 变 NaN 后被链尾 safety guard 清零成全静音，且 dyn_z 状态被污染不可
     * 自愈。
     * ENG-16（2026-12-21）：被开方数钳到 0 会让 alpha=0、a2=1——极点
     * 落在单位圆上（临界稳定），冲激不衰减。改为把 S 钳回合法域：域外
     * （被开方数 <= 0 或 NaN，s<=0 / 过大）时取使被开方数回到 1 的上界
     * S = (A+1/A)/((A+1/A)-1)；RBJ 标准 S=1 的被开方数为 2，恒在域内。
     * 域内取值行为不变。 */
    double alphaArg = (A + 1.0 / A) * (1.0 / s - 1.0) + 2.0;
    if (!(alphaArg > 0.0) || !std::isfinite(alphaArg)) {
        alphaArg = 1.0; /* [RV22 B-13] 删死赋值 s（alphaArg 直接置 1） */
    }
    const double alpha = sw / 2.0 * sqrt(alphaArg);
    const double sq = 2.0 * sqrt(A) * alpha;
    const double a0 = (A + 1.0) + (A - 1.0) * cw + sq;
    b0 = (A * ((A + 1.0) - (A - 1.0) * cw + sq)) / a0;
    b1 = (2.0 * A * ((A - 1.0) - (A + 1.0) * cw)) / a0;
    b2 = (A * ((A + 1.0) - (A - 1.0) * cw - sq)) / a0;
    a1 = (-2.0 * ((A - 1.0) + (A + 1.0) * cw)) / a0;
    a2 = ((A + 1.0) + (A - 1.0) * cw - sq) / a0;
}

/* RBJ high-shelf 系数。 */
inline void rbj_hshelf(double f0, double fs, double s, double gdb,
                       double& b0, double& b1, double& b2, double& a1, double& a2) {
    if (!std::isfinite(gdb)) gdb = 0.0; /* [RV22 B-13] */
    const double A = pow(10.0, gdb / 40.0);
    const double w0 = 2.0 * kDyneqPi * f0 / fs;
    const double cw = cos(w0), sw = sin(w0);
    /* 复核（2026-12-17）：同一域缺陷，见 rbj_lshelf 处注释。
     * ENG-16（2026-12-21）：同上，S 钳回合法域，不再出现 a2=1。 */
    double alphaArg = (A + 1.0 / A) * (1.0 / s - 1.0) + 2.0;
    if (!(alphaArg > 0.0) || !std::isfinite(alphaArg)) {
        alphaArg = 1.0; /* [RV22 B-13] 删死赋值 s（alphaArg 直接置 1） */
    }
    const double alpha = sw / 2.0 * sqrt(alphaArg);
    const double sq = 2.0 * sqrt(A) * alpha;
    const double a0 = (A + 1.0) - (A - 1.0) * cw + sq;
    b0 = (A * ((A + 1.0) + (A - 1.0) * cw + sq)) / a0;
    b1 = (-2.0 * A * ((A - 1.0) + (A + 1.0) * cw)) / a0;
    b2 = (A * ((A + 1.0) + (A - 1.0) * cw - sq)) / a0;
    a1 = (2.0 * ((A - 1.0) - (A + 1.0) * cw)) / a0;
    a2 = ((A + 1.0) - (A - 1.0) * cw - sq) / a0;
}

}  // namespace

/* ENG-16 测试钩子（声明见 engine_internal.h）：与上面 RT 用的同一套
 * 内联系数函数，dsp_boundary_test 直接链接后断言极点在单位圆内。 */
void dyneq_shelf_coeffs_for_test(int high_shelf, double f0, double fs, double s,
                                 double gdb, double* b0, double* b1, double* b2,
                                 double* a1, double* a2) {
    if (!b0 || !b1 || !b2 || !a1 || !a2) return; /* [RV22 B-13] */
    if (!std::isfinite(gdb)) gdb = 0.0;
    if (high_shelf)
        rbj_hshelf(f0, fs, s, gdb, *b0, *b1, *b2, *a1, *a2);
    else
        rbj_lshelf(f0, fs, s, gdb, *b0, *b1, *b2, *a1, *a2);
}

void dyneq_process(auradsp_handle h, float* io, int frames) {
    /* [PATCHED-AuraDSP P-029] 自研链在 ASRC 之外、处理设备率样本，系数须用 h->sample_rate（旧用工作率 jdsp.fs，96k 下 2 倍错位） */
    const double fs = h->sample_rate;
    if (fs <= 0.0) return;

    /* P3.1: 3 频段独立 Attack / Release 双时间常数 */
    double att[3] = {
        h->p.dyneq_b1_attack.load(std::memory_order_relaxed),
        h->p.dyneq_b2_attack.load(std::memory_order_relaxed),
        h->p.dyneq_b3_attack.load(std::memory_order_relaxed)
    };
    double rel[3] = {
        h->p.dyneq_b1_release.load(std::memory_order_relaxed),
        h->p.dyneq_b2_release.load(std::memory_order_relaxed),
        h->p.dyneq_b3_release.load(std::memory_order_relaxed)
    };
    for (int b = 0; b < 3; ++b) {
        if (att[b] < 0.1) att[b] = 0.1; if (att[b] > 100.0) att[b] = 100.0;
        if (rel[b] < 10.0) rel[b] = 10.0; if (rel[b] > 1000.0) rel[b] = 1000.0;
    }
    const double attCoef[3] = {
        exp(-1.0 / (att[0] * 0.001 * fs)),
        exp(-1.0 / (att[1] * 0.001 * fs)),
        exp(-1.0 / (att[2] * 0.001 * fs))
    };
    const double relCoef[3] = {
        exp(-1.0 / (rel[0] * 0.001 * fs)),
        exp(-1.0 / (rel[1] * 0.001 * fs)),
        exp(-1.0 / (rel[2] * 0.001 * fs))
    };

    /* 每段参数快照（band 0=Low shelf / 1=Mid bell / 2=High shelf）。 */
    struct BandCfg { bool en; double f, q, g, range, thr; };
    BandCfg cfg[3] = {
        {h->p.dyneq_l_enable.load(std::memory_order_relaxed) != 0,
         h->p.dyneq_l_freq.load(std::memory_order_relaxed),
         h->p.dyneq_l_q.load(std::memory_order_relaxed),
         h->p.dyneq_l_gain.load(std::memory_order_relaxed),
         h->p.dyneq_l_range.load(std::memory_order_relaxed),
         h->p.dyneq_l_threshold.load(std::memory_order_relaxed)},
        {h->p.dyneq_m_enable.load(std::memory_order_relaxed) != 0,
         h->p.dyneq_m_freq.load(std::memory_order_relaxed),
         h->p.dyneq_m_q.load(std::memory_order_relaxed),
         h->p.dyneq_m_gain.load(std::memory_order_relaxed),
         h->p.dyneq_m_range.load(std::memory_order_relaxed),
         h->p.dyneq_m_threshold.load(std::memory_order_relaxed)},
        {h->p.dyneq_h_enable.load(std::memory_order_relaxed) != 0,
         h->p.dyneq_h_freq.load(std::memory_order_relaxed),
         h->p.dyneq_h_q.load(std::memory_order_relaxed),
         h->p.dyneq_h_gain.load(std::memory_order_relaxed),
         h->p.dyneq_h_range.load(std::memory_order_relaxed),
         h->p.dyneq_h_threshold.load(std::memory_order_relaxed)},
    };
    const double fMin[3] = {20.0, 200.0, 2000.0};
    const double fMax[3] = {500.0, 8000.0, 20000.0};
    bool anyOn = false;
    for (int b = 0; b < 3; ++b) {
        if (cfg[b].en) anyOn = true;
        if (cfg[b].f < fMin[b]) cfg[b].f = fMin[b];
        if (cfg[b].f > fMax[b]) cfg[b].f = fMax[b];
        const double nyquist = fs * 0.49;
        if (cfg[b].f > nyquist) cfg[b].f = nyquist;
        if (b == 1) { if (cfg[b].q < 0.3) cfg[b].q = 0.3; if (cfg[b].q > 10.0) cfg[b].q = 10.0; }
        else { if (cfg[b].q < 0.5) cfg[b].q = 0.5; if (cfg[b].q > 2.0) cfg[b].q = 2.0; }
        if (cfg[b].g < -12.0) cfg[b].g = -12.0; if (cfg[b].g > 12.0) cfg[b].g = 12.0;
        if (cfg[b].range < 0.0) cfg[b].range = 0.0; if (cfg[b].range > 24.0) cfg[b].range = 24.0;
        if (cfg[b].thr < -60.0) cfg[b].thr = -60.0; if (cfg[b].thr > 0.0) cfg[b].thr = 0.0;
    }
    if (!anyOn) {
        h->gr_dyneq[0].store(0.0f, std::memory_order_relaxed);
        h->gr_dyneq[1].store(0.0f, std::memory_order_relaxed);
        h->gr_dyneq[2].store(0.0f, std::memory_order_relaxed);
        return;
    }
    /* 静态、动态衰减与检波 BPF 系数（每块现算，跟踪参数滑动）。 */
    double sb0[3], sb1[3], sb2[3], sa1[3], sa2[3];
    double rb0[3], rb1[3], rb2[3], ra1[3], ra2[3];
    double db0[3], db1[3], db2[3], da1[3], da2[3];
    double thrLin[3], attMax[3];
    for (int b = 0; b < 3; ++b) {
        if (b == 0) {
            rbj_lshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g, sb0[b], sb1[b], sb2[b], sa1[b], sa2[b]);
            rbj_lshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g - cfg[b].range,
                       rb0[b], rb1[b], rb2[b], ra1[b], ra2[b]);
        } else if (b == 1) {
            rbj_bell(cfg[b].f, fs, cfg[b].q, cfg[b].g, sb0[b], sb1[b], sb2[b], sa1[b], sa2[b]);
            rbj_bell(cfg[b].f, fs, cfg[b].q, cfg[b].g - cfg[b].range,
                     rb0[b], rb1[b], rb2[b], ra1[b], ra2[b]);
        } else {
            rbj_hshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g, sb0[b], sb1[b], sb2[b], sa1[b], sa2[b]);
            rbj_hshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g - cfg[b].range,
                       rb0[b], rb1[b], rb2[b], ra1[b], ra2[b]);
        }
        rbj_bpf(cfg[b].f, fs, cfg[b].q, db0[b], db1[b], db2[b], da1[b], da2[b]);
        thrLin[b] = pow(10.0, cfg[b].thr / 20.0);
        attMax[b] = 1.0 - pow(10.0, -cfg[b].range / 20.0);
    }

    double min_dg[3] = {1.0, 1.0, 1.0};

    for (int i = 0; i < frames; ++i) {
        double xl = io[i * 2], xr = io[i * 2 + 1];
        for (int b = 0; b < 3; ++b) {
            if (!cfg[b].en) continue;
            auto& st = h->dyneq_b[b];
            const double bL = db0[b] * xl + st.det_z1[0];
            st.det_z1[0] = db1[b] * xl - da1[b] * bL + st.det_z2[0];
            st.det_z2[0] = db2[b] * xl - da2[b] * bL;
            const double bR = db0[b] * xr + st.det_z1[1];
            st.det_z1[1] = db1[b] * xr - da1[b] * bR + st.det_z2[1];
            st.det_z2[1] = db2[b] * xr - da2[b] * bR;
            const double pk = fabs(bL) > fabs(bR) ? fabs(bL) : fabs(bR);
            const double coef = (pk > st.env[0]) ? attCoef[b] : relCoef[b];
            st.env[0] = pk + (st.env[0] - pk) * coef;
            st.env[1] = st.env[0];
            double over = (st.env[0] > thrLin[b])
                              ? (st.env[0] - thrLin[b]) / (st.env[0] + 1e-9) : 0.0;
            if (over > 1.0) over = 1.0;
            const double dg = 1.0 - attMax[b] * over;
            if (dg < min_dg[b]) min_dg[b] = dg;

            const double baseL = sb0[b] * xl + st.z1[0];
            st.z1[0] = sb1[b] * xl - sa1[b] * baseL + st.z2[0];
            st.z2[0] = sb2[b] * xl - sa2[b] * baseL;
            const double baseR = sb0[b] * xr + st.z1[1];
            st.z1[1] = sb1[b] * xr - sa1[b] * baseR + st.z2[1];
            st.z2[1] = sb2[b] * xr - sa2[b] * baseR;
            const double dynL = rb0[b] * xl + st.dyn_z1[0];
            st.dyn_z1[0] = rb1[b] * xl - ra1[b] * dynL + st.dyn_z2[0];
            st.dyn_z2[0] = rb2[b] * xl - ra2[b] * dynL;
            const double dynR = rb0[b] * xr + st.dyn_z1[1];
            st.dyn_z1[1] = rb1[b] * xr - ra1[b] * dynR + st.dyn_z2[1];
            st.dyn_z2[1] = rb2[b] * xr - ra2[b] * dynR;
            xl = baseL + over * (dynL - baseL);
            xr = baseR + over * (dynR - baseR);
        }
        io[i * 2] = (float)xl;
        io[i * 2 + 1] = (float)xr;
    }
    /* 截断次正常数。 */
    for (int b = 0; b < 3; ++b) {
        auto& st = h->dyneq_b[b];
        if (fabs(st.det_z1[0]) < 1e-15) st.det_z1[0] = 0.0;
        if (fabs(st.det_z2[0]) < 1e-15) st.det_z2[0] = 0.0;
        if (fabs(st.det_z1[1]) < 1e-15) st.det_z1[1] = 0.0;
        if (fabs(st.det_z2[1]) < 1e-15) st.det_z2[1] = 0.0;
        if (fabs(st.env[0]) < 1e-18) st.env[0] = 0.0;
        if (fabs(st.z1[0]) < 1e-15) st.z1[0] = 0.0;
        if (fabs(st.z2[0]) < 1e-15) st.z2[0] = 0.0;
        if (fabs(st.z1[1]) < 1e-15) st.z1[1] = 0.0;
        if (fabs(st.z2[1]) < 1e-15) st.z2[1] = 0.0;
        if (fabs(st.dyn_z1[0]) < 1e-15) st.dyn_z1[0] = 0.0;
        if (fabs(st.dyn_z2[0]) < 1e-15) st.dyn_z2[0] = 0.0;
        if (fabs(st.dyn_z1[1]) < 1e-15) st.dyn_z1[1] = 0.0;
        if (fabs(st.dyn_z2[1]) < 1e-15) st.dyn_z2[1] = 0.0;

        float gr_db = 0.0f;
        if (cfg[b].en && min_dg[b] < 0.999 && min_dg[b] > 1e-6) {
            gr_db = (float)(-20.0 * log10(min_dg[b]));
        }
        h->gr_dyneq[b].store(gr_db, std::memory_order_relaxed);
    }
}


void dyneq_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || ch <= 0 || frames <= 0) return;
    const uint32_t mask = (uint32_t)h->p.dyneq_channels.load(std::memory_order_relaxed);
    const int max_c = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    if ((mask & ((1u << max_c) - 1u)) == 0) {
        for (int b = 0; b < 3; ++b)
            h->gr_dyneq[b].store(0.0f, std::memory_order_relaxed);
        return;
    }

    const double fs = h->sample_rate;
    if (fs <= 0.0) return;

    /* P3.1: 3 频段独立 Attack / Release 双时间常数 */
    double att[3] = {
        h->p.dyneq_b1_attack.load(std::memory_order_relaxed),
        h->p.dyneq_b2_attack.load(std::memory_order_relaxed),
        h->p.dyneq_b3_attack.load(std::memory_order_relaxed)
    };
    double rel[3] = {
        h->p.dyneq_b1_release.load(std::memory_order_relaxed),
        h->p.dyneq_b2_release.load(std::memory_order_relaxed),
        h->p.dyneq_b3_release.load(std::memory_order_relaxed)
    };
    for (int b = 0; b < 3; ++b) {
        if (att[b] < 0.1) att[b] = 0.1; if (att[b] > 100.0) att[b] = 100.0;
        if (rel[b] < 10.0) rel[b] = 10.0; if (rel[b] > 1000.0) rel[b] = 1000.0;
    }
    const double attCoef[3] = {
        exp(-1.0 / (att[0] * 0.001 * fs)),
        exp(-1.0 / (att[1] * 0.001 * fs)),
        exp(-1.0 / (att[2] * 0.001 * fs))
    };
    const double relCoef[3] = {
        exp(-1.0 / (rel[0] * 0.001 * fs)),
        exp(-1.0 / (rel[1] * 0.001 * fs)),
        exp(-1.0 / (rel[2] * 0.001 * fs))
    };

    struct BandCfg { bool en; double f, q, g, range, thr; };
    BandCfg cfg[3] = {
        {h->p.dyneq_l_enable.load(std::memory_order_relaxed) != 0,
         h->p.dyneq_l_freq.load(std::memory_order_relaxed),
         h->p.dyneq_l_q.load(std::memory_order_relaxed),
         h->p.dyneq_l_gain.load(std::memory_order_relaxed),
         h->p.dyneq_l_range.load(std::memory_order_relaxed),
         h->p.dyneq_l_threshold.load(std::memory_order_relaxed)},
        {h->p.dyneq_m_enable.load(std::memory_order_relaxed) != 0,
         h->p.dyneq_m_freq.load(std::memory_order_relaxed),
         h->p.dyneq_m_q.load(std::memory_order_relaxed),
         h->p.dyneq_m_gain.load(std::memory_order_relaxed),
         h->p.dyneq_m_range.load(std::memory_order_relaxed),
         h->p.dyneq_m_threshold.load(std::memory_order_relaxed)},
        {h->p.dyneq_h_enable.load(std::memory_order_relaxed) != 0,
         h->p.dyneq_h_freq.load(std::memory_order_relaxed),
         h->p.dyneq_h_q.load(std::memory_order_relaxed),
         h->p.dyneq_h_gain.load(std::memory_order_relaxed),
         h->p.dyneq_h_range.load(std::memory_order_relaxed),
         h->p.dyneq_h_threshold.load(std::memory_order_relaxed)},
    };
    const double fMin[3] = {20.0, 200.0, 2000.0};
    const double fMax[3] = {500.0, 8000.0, 20000.0};
    bool anyOn = false;
    for (int b = 0; b < 3; ++b) {
        if (cfg[b].en) anyOn = true;
        if (cfg[b].f < fMin[b]) cfg[b].f = fMin[b];
        if (cfg[b].f > fMax[b]) cfg[b].f = fMax[b];
        const double nyquist = fs * 0.49;
        if (cfg[b].f > nyquist) cfg[b].f = nyquist;
        if (b == 1) { if (cfg[b].q < 0.3) cfg[b].q = 0.3; if (cfg[b].q > 10.0) cfg[b].q = 10.0; }
        else { if (cfg[b].q < 0.5) cfg[b].q = 0.5; if (cfg[b].q > 2.0) cfg[b].q = 2.0; }
        if (cfg[b].g < -12.0) cfg[b].g = -12.0; if (cfg[b].g > 12.0) cfg[b].g = 12.0;
        if (cfg[b].range < 0.0) cfg[b].range = 0.0; if (cfg[b].range > 24.0) cfg[b].range = 24.0;
        if (cfg[b].thr < -60.0) cfg[b].thr = -60.0; if (cfg[b].thr > 0.0) cfg[b].thr = 0.0;
    }
    if (!anyOn) {
        h->gr_dyneq[0].store(0.0f, std::memory_order_relaxed);
        h->gr_dyneq[1].store(0.0f, std::memory_order_relaxed);
        h->gr_dyneq[2].store(0.0f, std::memory_order_relaxed);
        return;
    }

    double sb0[3], sb1[3], sb2[3], sa1[3], sa2[3];
    double rb0[3], rb1[3], rb2[3], ra1[3], ra2[3];
    double db0[3], db1[3], db2[3], da1[3], da2[3];
    double thrLin[3], attMax[3];
    for (int b = 0; b < 3; ++b) {
        if (b == 0) {
            rbj_lshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g, sb0[b], sb1[b], sb2[b], sa1[b], sa2[b]);
            rbj_lshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g - cfg[b].range,
                       rb0[b], rb1[b], rb2[b], ra1[b], ra2[b]);
        } else if (b == 1) {
            rbj_bell(cfg[b].f, fs, cfg[b].q, cfg[b].g, sb0[b], sb1[b], sb2[b], sa1[b], sa2[b]);
            rbj_bell(cfg[b].f, fs, cfg[b].q, cfg[b].g - cfg[b].range,
                     rb0[b], rb1[b], rb2[b], ra1[b], ra2[b]);
        } else {
            rbj_hshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g, sb0[b], sb1[b], sb2[b], sa1[b], sa2[b]);
            rbj_hshelf(cfg[b].f, fs, cfg[b].q, cfg[b].g - cfg[b].range,
                       rb0[b], rb1[b], rb2[b], ra1[b], ra2[b]);
        }
        rbj_bpf(cfg[b].f, fs, cfg[b].q, db0[b], db1[b], db2[b], da1[b], da2[b]);
        thrLin[b] = pow(10.0, cfg[b].thr / 20.0);
        attMax[b] = 1.0 - pow(10.0, -cfg[b].range / 20.0);
    }

    double min_dg[3] = {1.0, 1.0, 1.0};
    for (int pair = 0; pair < max_c; pair += 2) {
        const bool first = (mask & (1u << pair)) != 0;
        const bool second = pair + 1 < max_c && (mask & (1u << (pair + 1))) != 0;
        if (!first && !second) continue;
        const int c0 = first ? pair : pair + 1;
        const int c1 = first && second ? pair + 1 : -1;
        const bool linked = c1 >= 0;
        for (int i = 0; i < frames; ++i) {
            double x0 = io[i * ch + c0];
            double x1 = linked ? io[i * ch + c1] : 0.0;
            for (int b = 0; b < 3; ++b) {
                if (!cfg[b].en) continue;
                auto& st = h->dyneq_b[b];
                const double bp0 = db0[b] * x0 + st.det_z1[c0];
                st.det_z1[c0] = db1[b] * x0 - da1[b] * bp0 + st.det_z2[c0];
                st.det_z2[c0] = db2[b] * x0 - da2[b] * bp0;
                double pk = fabs(bp0);
                if (linked) {
                    const double bp1 = db0[b] * x1 + st.det_z1[c1];
                    st.det_z1[c1] = db1[b] * x1 - da1[b] * bp1 + st.det_z2[c1];
                    st.det_z2[c1] = db2[b] * x1 - da2[b] * bp1;
                    if (fabs(bp1) > pk) pk = fabs(bp1);
                }
                const double coef = (pk > st.env[c0]) ? attCoef[b] : relCoef[b];
                st.env[c0] = pk + (st.env[c0] - pk) * coef;
                if (linked) st.env[c1] = st.env[c0];
                double over = (st.env[c0] > thrLin[b])
                                  ? (st.env[c0] - thrLin[b]) / (st.env[c0] + 1e-9) : 0.0;
                if (over > 1.0) over = 1.0;
                const double dg = 1.0 - attMax[b] * over;
                if (dg < min_dg[b]) min_dg[b] = dg;

                const double base0 = sb0[b] * x0 + st.z1[c0];
                st.z1[c0] = sb1[b] * x0 - sa1[b] * base0 + st.z2[c0];
                st.z2[c0] = sb2[b] * x0 - sa2[b] * base0;
                const double dyn0 = rb0[b] * x0 + st.dyn_z1[c0];
                st.dyn_z1[c0] = rb1[b] * x0 - ra1[b] * dyn0 + st.dyn_z2[c0];
                st.dyn_z2[c0] = rb2[b] * x0 - ra2[b] * dyn0;
                x0 = base0 + over * (dyn0 - base0);
                if (linked) {
                    const double base1 = sb0[b] * x1 + st.z1[c1];
                    st.z1[c1] = sb1[b] * x1 - sa1[b] * base1 + st.z2[c1];
                    st.z2[c1] = sb2[b] * x1 - sa2[b] * base1;
                    const double dyn1 = rb0[b] * x1 + st.dyn_z1[c1];
                    st.dyn_z1[c1] = rb1[b] * x1 - ra1[b] * dyn1 + st.dyn_z2[c1];
                    st.dyn_z2[c1] = rb2[b] * x1 - ra2[b] * dyn1;
                    x1 = base1 + over * (dyn1 - base1);
                }
            }
            io[i * ch + c0] = (float)x0;
            if (linked) io[i * ch + c1] = (float)x1;
        }
        for (int b = 0; b < 3; ++b) {
            auto& st = h->dyneq_b[b];
            for (int c = c0; c <= (linked ? c1 : c0); ++c) {
                if (fabs(st.det_z1[c]) < 1e-15) st.det_z1[c] = 0.0;
                if (fabs(st.det_z2[c]) < 1e-15) st.det_z2[c] = 0.0;
                if (fabs(st.env[c]) < 1e-18) st.env[c] = 0.0;
                if (fabs(st.z1[c]) < 1e-15) st.z1[c] = 0.0;
                if (fabs(st.z2[c]) < 1e-15) st.z2[c] = 0.0;
                if (fabs(st.dyn_z1[c]) < 1e-15) st.dyn_z1[c] = 0.0;
                if (fabs(st.dyn_z2[c]) < 1e-15) st.dyn_z2[c] = 0.0;
            }
        }
    }
    for (int b = 0; b < 3; ++b) {
        float gr_db = 0.0f;
        if (cfg[b].en && min_dg[b] < 0.999 && min_dg[b] > 1e-6) {
            gr_db = (float)(-20.0 * log10(min_dg[b]));
        }
        h->gr_dyneq[b].store(gr_db, std::memory_order_relaxed);
    }
}
