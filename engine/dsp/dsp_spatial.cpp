/* P spatial: L1 参数化 HRTF + 早期反射（影院/定位/中性三预设）
 * 位置：haas 后 / exciter 前（空间族最后一道音色工序之前）。
 * 参考：docs/10-架构/空间音效升级方案-2026-10-18.md
 *   5.0 虚拟扬声器（L-30/C0/R+30/LS-110/RS+110）→ 每源 ITD（Woodworth）
 *   + ILD（头影低通/远耳增益）+ 每源/每耳方向 pinna → B3c 矩形房间镜像源
 *   早期反射（2 阶）→ B3b 双耳全通扩散（左右不同延迟）
 *   → 输出增益 / 干湿比 / autogain。
 * 输入：立体声上混（L→L/LS，R→R/RS，C 取中置和；v1 不做 5.1 分离）。
 * RT：全部固定数组预分配；音频线程零分配/零锁/无 IO。
 * 头跟踪：spatial.headazim 始终作为手动/外部朝向消费；DSP 只做块级平滑。
 * 注意：本文件为 clean-room 参数模型，不包含第三方 HRIR 数据。 */
#include "engine_internal.h"

#include <cmath>
#include <cstring>

namespace {

// kSpatSpk/kSpatItdLen/kSpatHistLen 在 handle 结构体（engine_internal.h）
constexpr int kItdLen = auradsp_handle_s::kSpatItdLen;
constexpr int kHistLen = auradsp_handle_s::kSpatHistLen;
constexpr float kSpatDeg[5] = {-30.0f, 0.0f, 30.0f, -110.0f, 110.0f};
constexpr int kSpatImgMax = 12;        // B3c 镜像源上限（1 阶 4 + 2 阶 8）
constexpr float kSpatHeadR = 0.0875f;  // 头半径（m）
constexpr float kSpatSoundC = 343.0f;  // 声速（m/s）
constexpr float kPiF = 3.14159265358979f;

static_assert(sizeof(kSpatDeg) / sizeof(kSpatDeg[0]) <=
                  auradsp_handle_s::kSpatSpk,
              "stereo speaker table must fit handle state");

// 5.1/6.1/7.1 声道序 → 方位角由 layout_for 在 binaural 路径统一解析。

inline float spat_clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

inline float spat_wrap_deg(float deg) {
    while (deg > 180.0f) deg -= 360.0f;
    while (deg < -180.0f) deg += 360.0f;
    return deg;
}

/* ENG-19 / BUG-S06：角度平滑必须走最短弧。直接对 ±180° 两侧的目标做线性
 * 平滑会让 179°→−179° 穿过 0° 扫一整圈（声像短暂乱转）。先把目标折到与
 * 当前值差最小的等价角，再插值。 */
inline float spat_shortest_target(float current, float target) {
    return current + spat_wrap_deg(target - current);
}

}  // namespace

float spatial_itd_samples(float degrees, float sample_rate) {
    const float absolute = fabsf(spat_wrap_deg(degrees));
    const float folded = fminf(absolute, 180.0f - absolute);
    const float th = folded * kPiF / 180.0f;
    const float d = kSpatHeadR / kSpatSoundC * (th + sinf(th)) * sample_rate;
    return spat_clampf(d, 0.0f, (float)(kItdLen - 1));
}

float spatial_far_ear_fc(float degrees) {
    /* ENG-02: degrees in, degrees out. The old inline form divided by
     * (110 * pi / 180) ~= 1.92, saturating the far-ear lowpass at
     * 2500 Hz for any source beyond ~1.92 degrees off-axis. */
    const float ax2 = spat_clampf(fabsf(degrees) / 110.0f, 0.0f, 1.0f);
    return spat_clampf(8000.0f - 5500.0f * ax2, 1500.0f, 8000.0f);
}

void spatial_pinna_peak(float degrees, float far_weight,
                        float* frequency, float* gain_db) {
    const float t = spat_clampf((fabsf(degrees) - 75.0f) / 30.0f, 0.0f, 1.0f);
    const float rear = t * t * (3.0f - 2.0f * t);
    *frequency = 8200.0f + 2300.0f * rear;
    *gain_db = 2.2f - 6.2f * rear - spat_clampf(far_weight, 0.0f, 1.0f);
}


/* RBJ peaking 系数（每块现算；fs 相关，控制线程无法预计算） */
static inline void spat_peaking(float fs, float fc, float q, float dbg,
                                float* b0, float* b1, float* b2, float* a1,
                                float* a2) {
    fc = spat_clampf(fc, 20.0f, fs * 0.45f);
    const float w0 = 2.0f * kPiF * fc / fs;
    const float c = cosf(w0), s = sinf(w0);
    const float a = powf(10.0f, dbg / 40.0f);
    const float alpha = s / (2.0f * q);
    const float a0 = 1.0f + alpha / a;
    *b0 = (1.0f + alpha * a) / a0;
    *b1 = (-2.0f * c) / a0;
    *b2 = (1.0f - alpha * a) / a0;
    *a1 = (-2.0f * c) / a0;
    *a2 = (1.0f - alpha / a) / a0;
}

/* DF1 biquad；state = {x1,x2,y1,y2} */
static inline float spat_bq(float* st, float b0, float b1, float b2,
                            float a1, float a2, float x) {
    const float y = b0 * x + b1 * st[0] + b2 * st[1]
                    - a1 * st[2] - a2 * st[3];
    st[1] = st[0];
    st[0] = x;
    st[3] = st[2];
    st[2] = y;
    return y;
}

static inline float spat_read_delay(const float* ring, int pos, float delay) {
    const int di = (int)delay;
    const float frac = delay - (float)di;
    int i0 = pos - di;
    i0 %= kItdLen;
    if (i0 < 0) i0 += kItdLen;
    int i1 = i0 - 1;
    if (i1 < 0) i1 += kItdLen;
    return ring[i0] * (1.0f - frac) + ring[i1] * frac;
}

static inline void spat_render_source(auradsp_handle h, int source, float m,
                                      float degrees, float itd, float far_gain,
                                      float far_lp_a, const float* b0,
                                      const float* b1, const float* b2,
                                      const float* a1, const float* a2,
                                      float& out_l, float& out_r) {
    float near_l = spat_bq(h->spat_src_pinna[source][0][0],
                           b0[0], b1[0], b2[0], a1[0], a2[0], m);
    near_l = spat_bq(h->spat_src_pinna[source][0][1],
                     b0[1], b1[1], b2[1], a1[1], a2[1], near_l);
    float near_r = spat_bq(h->spat_src_pinna[source][1][0],
                           b0[2], b1[2], b2[2], a1[2], a2[2], m);
    near_r = spat_bq(h->spat_src_pinna[source][1][1],
                     b0[3], b1[3], b2[3], a1[3], a2[3], near_r);

    float* ring = h->spat_ring[source];
    int pos = h->spat_ring_pos[source];
    ring[pos] = m;
    const float delayed = spat_read_delay(ring, pos, itd);
    float farValue = h->spat_lp[source] + far_lp_a * (delayed - h->spat_lp[source]);
    if (fabsf(farValue) < 1e-15f) farValue = 0.0f;
    h->spat_lp[source] = farValue;

    if (fabsf(degrees) < 0.5f) {
        out_l += near_l;
        out_r += near_r;
    } else {
        farValue *= far_gain;
        /* [B3-R1] 远耳走自己的一组 biquad 状态。共用近耳状态会让刚刚算完、
         * 随后被丢弃的近耳分量继续留在滤波器记忆里，远耳第一个样本就把它
         * 读出来。 */
        float far_l = spat_bq(h->spat_src_far_pinna[source][0][0],
                              b0[0], b1[0], b2[0], a1[0], a2[0], farValue);
        far_l = spat_bq(h->spat_src_far_pinna[source][0][1],
                        b0[1], b1[1], b2[1], a1[1], a2[1], far_l);
        float far_r = spat_bq(h->spat_src_far_pinna[source][1][0],
                              b0[2], b1[2], b2[2], a1[2], a2[2], farValue);
        far_r = spat_bq(h->spat_src_far_pinna[source][1][1],
                        b0[3], b1[3], b2[3], a1[3], a2[3], far_r);
        /* 直达声只进近耳、延迟声只进远耳——旧实现如此，是本轮重构把两侧
         * 按 (1-w)/w 混合，等于把未延迟的直达声按权重漏进远耳（实测 110°
         * 时远耳首达从 ITD 位置提前到 0，强度约为远耳峰值的 28%），ITD 线
         * 索因此被削。只有接近正后方时两耳才真正等价，那时才需要对称化。 */
        float ear_l = (degrees > 0.0f) ? far_l : near_l;
        float ear_r = (degrees > 0.0f) ? near_r : far_r;
        const float folded = fminf(fabsf(degrees), 180.0f - fabsf(degrees));
        const float sym =
            1.0f - spat_clampf(folded / 30.0f, 0.0f, 1.0f);
        if (sym > 0.0f) {
            const float mid = 0.5f * (ear_l + ear_r);
            ear_l += (mid - ear_l) * sym;
            ear_r += (mid - ear_r) * sym;
        }
        out_l += ear_l;
        out_r += ear_r;
    }
    if (++pos >= kItdLen) pos = 0;
    h->spat_ring_pos[source] = pos;
}


/* ---- B3b：早期反射全通扩散 ------------------------------------------------
 * Schroeder 全通：H(z)=(-g+z^-D)/(1-gz^-D)，幅频恒为 1，只改相位/瞬态。
 * 左右耳使用不同延迟，降低双耳相关；两级串联避免单级扩散不足。 */
static inline float spat_ap_tick(float* buf, int& pos, int len, float g,
                                 float x) {
    const float z = buf[pos];
    const float y = z - g * x;
    buf[pos] = x + g * y;
    if (++pos >= len) pos = 0;
    return y;
}

static inline void spat_decorrelate(auradsp_handle h, float fs,
                                    float* l, float* r) {
    static const float kMsL[2] = {1.7f, 3.1f};
    static const float kMsR[2] = {2.3f, 4.1f};
    const float g = 0.55f;
    for (int stage = 0; stage < 2; ++stage) {
        int nl = (int)(kMsL[stage] * fs / 1000.0f + 0.5f);
        int nr = (int)(kMsR[stage] * fs / 1000.0f + 0.5f);
        if (nl < 1) nl = 1;
        if (nr < 1) nr = 1;
        if (nl >= auradsp_handle_s::kSpatApMax)
            nl = auradsp_handle_s::kSpatApMax - 1;
        if (nr >= auradsp_handle_s::kSpatApMax)
            nr = auradsp_handle_s::kSpatApMax - 1;
        *l = spat_ap_tick(h->spat_ap_buf[0][stage], h->spat_ap_pos[0][stage],
                          nl, g, *l);
        *r = spat_ap_tick(h->spat_ap_buf[1][stage], h->spat_ap_pos[1][stage],
                          nr, g, *r);
    }
}

/* ---- B3c：矩形房间镜像源早期反射 -----------------------------------------
 * 2 阶 shoebox：虚拟声源置于听者正前 dSrc（反射总线为 mono send，单源
 * 近似；逐源镜像留待 HRIR/对象阶段），镜像到 ±x/±y 墙（1 阶）及
 * 二次像（同轴 + 对角，2 阶）。每块由 room（房间尺寸 + 墙面反射率）与
 * head（头朝向）解出 tap 列表：延迟 = 镜像源距离 / 声速；方位经头旋转后
 * 用连续头影（near/far）给出左右耳增益。
 * 与直达声共用同一坐标系与 history 延迟线；room=0 时无反射。
 * 镜像 x 严格对称 → head=0 时左右耳能量对等（mono 兼容）。 */
int spat_image_taps(float fs, float room, float head,
                    SpatialImageTap* taps, int cap) {
    if (room <= 0.0005f || cap <= 0) return 0;
    const float hx = 0.8f + 1.7f * room;   // 房间半宽（m）
    const float hy = 1.2f + 2.3f * room;   // 房间半深（m）
    const float ey = 1.5f;                 // 虚拟声源前向距离（m）
    const float refl = 0.5f + 0.4f * room; // 墙面反射率
    const float roomG = room;              // room=0 时整体静音

    float ix[kSpatImgMax];
    float iy[kSpatImgMax];
    int ord[kSpatImgMax];
    int n = 0;
    // 1 阶：左右墙、前后墙
    ix[n] = 2.0f * hx;  iy[n] = ey;  ord[n++] = 1;
    ix[n] = -2.0f * hx; iy[n] = ey;  ord[n++] = 1;
    ix[n] = 0.0f; iy[n] = 2.0f * hy - ey;  ord[n++] = 1;
    ix[n] = 0.0f; iy[n] = -2.0f * hy - ey; ord[n++] = 1;
    // 2 阶同轴
    ix[n] = 4.0f * hx;  iy[n] = ey;  ord[n++] = 2;
    ix[n] = -4.0f * hx; iy[n] = ey;  ord[n++] = 2;
    ix[n] = 0.0f; iy[n] = 4.0f * hy + ey;  ord[n++] = 2;
    ix[n] = 0.0f; iy[n] = ey - 4.0f * hy; ord[n++] = 2;
    // 2 阶对角
    for (int sx = -1; sx <= 1; sx += 2) {
        for (int sy = -1; sy <= 1; sy += 2) {
            ix[n] = (float)sx * 2.0f * hx;
            iy[n] = (float)sy * 4.0f * hy + ey;
            ord[n++] = 2;
        }
    }

    int m = 0;
    for (int k = 0; k < n && m < cap; ++k) {
        const float dist = sqrtf(ix[k] * ix[k] + iy[k] * iy[k]);
        int off = (int)(dist / kSpatSoundC * fs + 0.5f);
        if (off < 1) off = 1;
        if (off >= kHistLen) off = kHistLen - 1;
        const float az = spat_wrap_deg(
            atan2f(ix[k], iy[k]) * 180.0f / kPiF - head);
        const float s = sinf(az * kPiF / 180.0f);
        float gl = 1.0f, gr = 1.0f;
        if (s > 0.0f) gl = 1.0f - 0.5f * s;   // 声源偏右 → 右近左远
        else gr = 1.0f - 0.5f * (-s);
        const float rp = (ord[k] >= 2) ? refl * refl : refl;
        const float g = roomG * rp / (dist < 0.5f ? 0.5f : dist);
        taps[m].off = off;
        taps[m].gL = g * gl;
        taps[m].gR = g * gr;
        ++m;
    }
    return m;
}

/* 开关切换 / 拓扑变更时调用：清空全部 RT 状态，避免残留瞬态。
 * [PATCHED-AuraDSP P-047] L-02：改由 **音频线程** 调用（reset_channel_state_rt
 * 在 auradsp_process 入口消费 reset_req 时执行）—— 原先由控制线程直调，
 * 与 RT 正在使用这些状态并发 ⇒ 数据竞争。本函数只做 memset + 标量写，
 * RT 安全（无分配、无锁、无 IO）。 */
void spatial_reset(auradsp_handle h) {
    if (!h) return;
    for (int s = 0; s < auradsp_handle_s::kSpatSpk; ++s) {
        memset(h->spat_ring[s], 0, sizeof(h->spat_ring[s]));
        h->spat_ring_pos[s] = 0;
        h->spat_lp[s] = 0.0f;
        memset(h->spat_src_pinna[s], 0, sizeof(h->spat_src_pinna[s]));
        memset(h->spat_src_far_pinna[s],
               0, sizeof(h->spat_src_far_pinna[s]));
    }
    memset(h->spat_hist, 0, sizeof(h->spat_hist));
    h->spat_hist_pos = 0;
    memset(h->spat_pinna, 0, sizeof(h->spat_pinna));
    memset(h->spat_ap_buf, 0, sizeof(h->spat_ap_buf));
    memset(h->spat_ap_pos, 0, sizeof(h->spat_ap_pos));
    h->spat_lfe_lp = 0.0f;
    h->spat_ag_in = 0.0;
    h->spat_ag_out = 0.0;
    h->spat_ag_comp = 1.0;
    h->spat_g_sm = 1.0f;

    const float mix = spat_clampf(
        h->p.spatial_mix.load(std::memory_order_relaxed), 0.0f, 1.0f);
    h->spat_mix_sm = mix;
    h->spat_headazim_sm = spat_clampf(
        h->p.spatial_headazim.load(std::memory_order_relaxed), -180.0f, 180.0f);
}


void spatial_process(auradsp_handle h, float* io, int frames) {
    if (!h || !io || frames <= 0) return;

    const float fs = (h->sample_rate > 0.0f) ? (float)h->sample_rate : 48000.0f;
    const float room = spat_clampf(
        h->p.spatial_room.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float width = spat_clampf(
        h->p.spatial_width.load(std::memory_order_relaxed), 0.5f, 1.5f);
    const float center = spat_clampf(
        h->p.spatial_center.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float outgDb = h->p.spatial_outgain.load(std::memory_order_relaxed);
    const bool ag = h->p.spatial_autogain.load(std::memory_order_relaxed) != 0;
    const float mixTarget = spat_clampf(
        h->p.spatial_mix.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float elev = spat_clampf(
        h->p.spatial_elevation.load(std::memory_order_relaxed), -30.0f, 30.0f);

    // 头跟踪：块级平滑（~15ms），避免参数/传感器跳变造成声像台阶
    const float headTarget = spat_clampf(
        h->p.spatial_headazim.load(std::memory_order_relaxed), -180.0f, 180.0f);
    float head = h->spat_headazim_sm;
    if (!(head == head)) head = headTarget;
    const float blockTau = 0.015f;
    const float blockAlpha = expf(-(float)frames / (blockTau * fs));
    head = blockAlpha * head +
           (1.0f - blockAlpha) * spat_shortest_target(head, headTarget);
    head = spat_wrap_deg(head);
    if (!(head == head)) head = headTarget;

    // 每源方位（已应用头旋转）
    float srcDeg[5];
    float nearRWeight[5];
    for (int s = 0; s < 5; ++s) {
        srcDeg[s] = spat_wrap_deg(kSpatDeg[s] * width - head);
        nearRWeight[s] = 0.5f + 0.5f * sinf(srcDeg[s] * kPiF / 180.0f);
    }

    // 每源 ITD / ILD 系数
    float itdSamp[5];
    float farGain[5];
    float farLpA[5];
    for (int s = 0; s < 5; ++s) {
        const float deg = srcDeg[s];
        itdSamp[s] = spatial_itd_samples(deg, fs);

        const float ax = spat_clampf(fabsf(deg) / 90.0f, 0.0f, 1.0f);
        farGain[s] = 1.0f - 0.5f * ax;  // 远端 -6dB

        const float fc = spatial_far_ear_fc(deg);
        farLpA[s] = 1.0f - expf(-2.0f * kPiF * fc / fs);
    }

    // 每源/每耳方向 pinna：stage0 前后向，stage1 仰角 notch 移动
    float pb0[5][2][2], pb1[5][2][2], pb2[5][2][2];
    float pa1[5][2][2], pa2[5][2][2];
    const float ev = spat_clampf(elev / 30.0f, -1.0f, 1.0f);
    for (int s = 0; s < 5; ++s) {
        const float deg = srcDeg[s];
        for (int ear = 0; ear < 2; ++ear) {
            /* 远耳权重只落在远耳上：中置时两耳都是"近耳"（权重 0，峰增益回到
             * 2.2dB），硬声像时远耳拿满 1（-1dB）。旧写法用 nearRWeight 直接
             * 当权重，中置两耳各扣 0.5dB，是 50:50 混合的副产物而非设计。 */
            const float lateral = fabsf(2.0f * nearRWeight[s] - 1.0f);
            const bool far_is_left = nearRWeight[s] > 0.5f;
            const float farWeight =
                ((ear == 0) == far_is_left) ? lateral : 0.0f;
            float fc0 = 0.0f, g0 = 0.0f;
            spatial_pinna_peak(deg, farWeight, &fc0, &g0);
            spat_peaking(fs, fc0, 1.1f, g0,
                         &pb0[s][ear][0], &pb1[s][ear][0], &pb2[s][ear][0],
                         &pa1[s][ear][0], &pa2[s][ear][0]);

            const float fc1 = 7200.0f + 2600.0f * ev;
            const float g1 = -2.2f * (0.7f + 0.3f * fabsf(ev));
            spat_peaking(fs, fc1, 2.0f, g1,
                         &pb0[s][ear][1], &pb1[s][ear][1], &pb2[s][ear][1],
                         &pa1[s][ear][1], &pa2[s][ear][1]);
        }
    }

    // 反射总线 pinna（保留原全局双 biquad，仅作用于早期反射）
    float rb0[2], rb1[2], rb2[2], ra1[2], ra2[2];
    spat_peaking(fs, 8000.0f, 1.0f, 2.5f,
                 &rb0[0], &rb1[0], &rb2[0], &ra1[0], &ra2[0]);
    spat_peaking(fs, 12500.0f, 2.0f, -3.0f,
                 &rb0[1], &rb1[1], &rb2[1], &ra1[1], &ra2[1]);

    SpatialImageTap rtaps[kSpatImgMax];
    const int nTaps = spat_image_taps(fs, room, head, rtaps, kSpatImgMax);
    const float outG = powf(10.0f, spat_clampf(outgDb, -12.0f, 6.0f) * 0.05f);

    double rin = 0.0;
    if (ag) {
        double e = 0.0;
        for (int i = 0; i < frames * 2; ++i) e += (double)io[i] * io[i];
        rin = sqrt(e / (double)(frames * 2) + 1e-12);
    }

    const float alpha = (float)exp(-1.0 / (0.002 * (double)fs));
    const float beta = 1.0f - alpha;
    float g_sm = h->spat_g_sm;
    float mix_sm = h->spat_mix_sm;

    /* PF-4：等能量归一化（消除多源直加的能量暴涨）提出每样本循环 ——
     * center/room 均为块内不变量，sqrtf 与样本无关；表达式与原逐样本
     * 计算逐位一致。 */
    const float spat_norm = 1.0f /
        sqrtf(2.0f + 0.5f * center * center + 0.98f +
              (room > 0.001f ? room * 0.4f : 0.0f));

    for (int i = 0; i < frames; ++i) {
        const float inL = io[i * 2], inR = io[i * 2 + 1];
        const float mC = 0.5f * (inL + inR) * center;
        const float mSpk[5] = {inL, mC, inR, inL * 0.7f, inR * 0.7f};
        float oL = 0.0f, oR = 0.0f;

        for (int s = 0; s < 5; ++s) {
            spat_render_source(h, s, mSpk[s], srcDeg[s], itdSamp[s],
                               farGain[s], farLpA[s], &pb0[s][0][0],
                               &pb1[s][0][0], &pb2[s][0][0],
                               &pa1[s][0][0], &pa2[s][0][0], oL, oR);
        }

        // B3c 镜像源早期反射（mono 下混历史；tap 由房间几何逐块解出）
        float eL = 0.0f, eR = 0.0f;
        h->spat_hist[h->spat_hist_pos] = 0.5f * (inL + inR);
        for (int t = 0; t < nTaps; ++t) {
            int rp = h->spat_hist_pos - rtaps[t].off;
            rp %= kHistLen; if (rp < 0) rp += kHistLen;
            const float v = h->spat_hist[rp];
            eL += v * rtaps[t].gL;
            eR += v * rtaps[t].gR;
        }
        if (++h->spat_hist_pos >= kHistLen) h->spat_hist_pos = 0;

        // 反射总线走原全局 pinna；直达声已按源/耳处理，不再二次滤波
        eL = spat_bq(h->spat_pinna[0][0], rb0[0], rb1[0], rb2[0],
                     ra1[0], ra2[0], eL);
        eL = spat_bq(h->spat_pinna[1][0], rb0[1], rb1[1], rb2[1],
                     ra1[1], ra2[1], eL);
        eR = spat_bq(h->spat_pinna[0][1], rb0[0], rb1[0], rb2[0],
                     ra1[0], ra2[0], eR);
        eR = spat_bq(h->spat_pinna[1][1], rb0[1], rb1[1], rb2[1],
                     ra1[1], ra2[1], eR);
        spat_decorrelate(h, fs, &eL, &eR);

        g_sm = alpha * g_sm + beta * outG;
        const float wetL = (oL + eL) * spat_norm * g_sm;
        const float wetR = (oR + eR) * spat_norm * g_sm;

        mix_sm = alpha * mix_sm + beta * mixTarget;
        io[i * 2] = inL + (wetL - inL) * mix_sm;
        io[i * 2 + 1] = inR + (wetR - inR) * mix_sm;
    }

    h->spat_g_sm = (fabsf(g_sm) < 1e-15f) ? 0.0f : g_sm;
    h->spat_mix_sm = spat_clampf(mix_sm, 0.0f, 1.0f);
    h->spat_headazim_sm = head;

    /* R-03（2026-12-11）：控制线程请求复位自动增益平滑量，由 RT 消费。 */
    if (h->spat_ag_reset_req.exchange(false, std::memory_order_relaxed)) {
        h->spat_ag_in = h->spat_ag_out = 0.0;
        h->spat_ag_comp = 1.0;
    }

    // 自动增益（与 reverb 同式；mix=0 时保持纯直通，不做增益改写）
    if (ag && mixTarget > 0.001f) {
        double e = 0.0;
        for (int i = 0; i < frames * 2; ++i) e += (double)io[i] * io[i];
        const double rout = sqrt(e / (double)(frames * 2) + 1e-12);
        h->spat_ag_in += (rin - h->spat_ag_in) * 0.05;
        h->spat_ag_out += (rout - h->spat_ag_out) * 0.05;
        double desired = 1.0;
        if (h->spat_ag_in > 1e-6 && h->spat_ag_out > 1e-6)
            desired = h->spat_ag_in / h->spat_ag_out;
        desired = (desired < 0.25) ? 0.25 : ((desired > 4.0) ? 4.0 : desired);
        h->spat_ag_comp += (desired - h->spat_ag_comp) * 0.1;
        const float g = (float)h->spat_ag_comp;
        if (g != 1.0f) {
            for (int i = 0; i < frames * 2; ++i) io[i] *= g;
        }
    }
}


/* 6/8ch ? 2ch ???????B1??
 * ??? WAVEFORMATEX ????FL FR C LFE SL SR [BL BR]?4ch ? FL FR BL BR?
 * ?? stereo L/R?LFE ??????????/??????? pinna + ITD/ILD?
 * ????engine_chain??? stereo ???????????? FL/FR??????
 * ? spatial_process ?? ring/pinna/?????????? spatial_reset ??? */
void spatial_binaural_process(auradsp_handle h, const float* in, float* stereo,
                              int frames, int ch) {
    if (!h || !in || !stereo || frames <= 0 || ch < 2) return;
    if (ch == 2) {
        for (int i = 0; i < frames * 2; ++i) stereo[i] = in[i];
        return;
    }

    const float fs = (h->sample_rate > 0.0f) ? (float)h->sample_rate : 48000.0f;
    const float room = spat_clampf(
        h->p.spatial_room.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float width = spat_clampf(
        h->p.spatial_width.load(std::memory_order_relaxed), 0.5f, 1.5f);
    const float center = spat_clampf(
        h->p.spatial_center.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float outgDb = h->p.spatial_outgain.load(std::memory_order_relaxed);
    const bool ag = h->p.spatial_autogain.load(std::memory_order_relaxed) != 0;
    const float mixTarget = spat_clampf(
        h->p.spatial_mix.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float elev = spat_clampf(
        h->p.spatial_elevation.load(std::memory_order_relaxed), -30.0f, 30.0f);

    const float headTarget = spat_clampf(
        h->p.spatial_headazim.load(std::memory_order_relaxed), -180.0f, 180.0f);
    float head = h->spat_headazim_sm;
    if (!(head == head)) head = headTarget;
    const float blockAlpha = expf(-(float)frames / (0.015f * fs));
    head = blockAlpha * head +
           (1.0f - blockAlpha) * spat_shortest_target(head, headTarget);
    head = spat_wrap_deg(head);
    if (!(head == head)) head = headTarget;

    const int nsrc = (ch > auradsp_handle_s::kSpatSpk)
                         ? auradsp_handle_s::kSpatSpk : ch;
    const SpeakerLayout ly = layout_for(ch);
    float srcDeg[8];
    float nearRWeight[8];
    for (int c = 0; c < nsrc; ++c) {
        float base = 0.0f;
        if (c == ly.fl) base = -30.0f;
        else if (c == ly.fr) base = 30.0f;
        else if (c == ly.c) base = 0.0f;
        else if (c == ly.lfe) base = 0.0f;
        else if (c == ly.sl) base = -110.0f;
        else if (c == ly.sr) base = 110.0f;
        else if (c == ly.bl) base = -150.0f;
        else if (c == ly.br) base = 150.0f;
        else if (c == ly.bc) base = 180.0f;
        srcDeg[c] = spat_wrap_deg((c == ly.c) ? -head : base * width - head);
        nearRWeight[c] = 0.5f + 0.5f * sinf(srcDeg[c] * kPiF / 180.0f);
    }

    float itdSamp[8], farGain[8], farLpA[8];
    for (int c = 0; c < nsrc; ++c) {
        const float deg = srcDeg[c];
        itdSamp[c] = spatial_itd_samples(deg, fs);
        const float ax = spat_clampf(fabsf(deg) / 90.0f, 0.0f, 1.0f);
        farGain[c] = 1.0f - 0.5f * ax;
        const float fc = spatial_far_ear_fc(deg);
        farLpA[c] = 1.0f - expf(-2.0f * kPiF * fc / fs);
    }

    float pb0[8][2][2], pb1[8][2][2], pb2[8][2][2];
    float pa1[8][2][2], pa2[8][2][2];
    const float ev = spat_clampf(elev / 30.0f, -1.0f, 1.0f);
    for (int c = 0; c < nsrc; ++c) {
        const float deg = srcDeg[c];
        for (int ear = 0; ear < 2; ++ear) {
            /* 同 stereo 路径：远耳权重只落在远耳上（中置两耳 0，峰增益 2.2dB）。 */
            const float lateral = fabsf(2.0f * nearRWeight[c] - 1.0f);
            const bool far_is_left = nearRWeight[c] > 0.5f;
            const float farWeight =
                ((ear == 0) == far_is_left) ? lateral : 0.0f;
            float fc0 = 0.0f, g0 = 0.0f;
            spatial_pinna_peak(deg, farWeight, &fc0, &g0);
            spat_peaking(fs, fc0, 1.1f, g0,
                         &pb0[c][ear][0], &pb1[c][ear][0], &pb2[c][ear][0],
                         &pa1[c][ear][0], &pa2[c][ear][0]);
            const float fc1 = 7200.0f + 2600.0f * ev;
            const float g1 = -2.2f * (0.7f + 0.3f * fabsf(ev));
            spat_peaking(fs, fc1, 2.0f, g1,
                         &pb0[c][ear][1], &pb1[c][ear][1], &pb2[c][ear][1],
                         &pa1[c][ear][1], &pa2[c][ear][1]);
        }
    }

    float rb0[2], rb1[2], rb2[2], ra1[2], ra2[2];
    spat_peaking(fs, 8000.0f, 1.0f, 2.5f,
                 &rb0[0], &rb1[0], &rb2[0], &ra1[0], &ra2[0]);
    spat_peaking(fs, 12500.0f, 2.0f, -3.0f,
                 &rb0[1], &rb1[1], &rb2[1], &ra1[1], &ra2[1]);

    SpatialImageTap rtaps[kSpatImgMax];
    const int nTaps = spat_image_taps(fs, room, head, rtaps, kSpatImgMax);
    const float outG = powf(10.0f, spat_clampf(outgDb, -12.0f, 6.0f) * 0.05f);
    const float lfeA = 1.0f - expf(-2.0f * kPiF * 120.0f / fs);
    const float cGain = 0.5f + 0.5f * center;
    const float norm = 1.0f / sqrtf(2.0f + 0.5f * (float)(nsrc - 2));

    double rin = 0.0;
    if (ag) {
        double e = 0.0;
        for (int i = 0; i < frames * ch; ++i) e += (double)in[i] * in[i];
        rin = sqrt(e / (double)(frames * ch) + 1e-12);
    }

    const float alpha = (float)exp(-1.0 / (0.002 * (double)fs));
    const float beta = 1.0f - alpha;
    float g_sm = h->spat_g_sm;
    float mix_sm = h->spat_mix_sm;

    for (int i = 0; i < frames; ++i) {
        const float* sp = in + (size_t)i * ch;
        float dryL = 0.0f, dryR = 0.0f, monoSend = 0.0f;
        float oL = 0.0f, oR = 0.0f;

        for (int c = 0; c < nsrc; ++c) {
            const float s = sp[c];
            if (c == ly.fl) { dryL += s; monoSend += 0.5f * s; }
            else if (c == ly.fr) { dryR += s; monoSend += 0.5f * s; }
            else if (c == ly.c) { dryL += s * 0.70710678f; dryR += s * 0.70710678f; monoSend += 0.70710678f * s; }
            else if (c == ly.lfe) continue;
            else if (c == ly.sl || c == ly.bl) { dryL += s * 0.70710678f; monoSend += 0.5f * s; }
            else if (c == ly.sr || c == ly.br) { dryR += s * 0.70710678f; monoSend += 0.5f * s; }
            else if (c == ly.bc) { dryL += s * 0.70710678f; dryR += s * 0.70710678f; monoSend += 0.5f * s; }

            const float m = (c == ly.c) ? s * cGain : s;
            spat_render_source(h, c, m, srcDeg[c], itdSamp[c],
                               farGain[c], farLpA[c], &pb0[c][0][0],
                               &pb1[c][0][0], &pb2[c][0][0],
                               &pa1[c][0][0], &pa2[c][0][0], oL, oR);
        }

        if (ch >= 6) {
            const float lfe = sp[3];
            h->spat_lfe_lp += lfeA * (lfe - h->spat_lfe_lp);
            const float lfeSig = h->spat_lfe_lp * 0.5f;
            dryL += lfeSig;
            dryR += lfeSig;
            oL += lfeSig;
            oR += lfeSig;
        }

        float eL = 0.0f, eR = 0.0f;
        h->spat_hist[h->spat_hist_pos] = monoSend;
        for (int t = 0; t < nTaps; ++t) {
            int rp = h->spat_hist_pos - rtaps[t].off;
            rp %= kHistLen; if (rp < 0) rp += kHistLen;
            const float v = h->spat_hist[rp];
            eL += v * rtaps[t].gL;
            eR += v * rtaps[t].gR;
        }
        if (++h->spat_hist_pos >= kHistLen) h->spat_hist_pos = 0;
        eL = spat_bq(h->spat_pinna[0][0], rb0[0], rb1[0], rb2[0],
                     ra1[0], ra2[0], eL);
        eL = spat_bq(h->spat_pinna[1][0], rb0[1], rb1[1], rb2[1],
                     ra1[1], ra2[1], eL);
        eR = spat_bq(h->spat_pinna[0][1], rb0[0], rb1[0], rb2[0],
                     ra1[0], ra2[0], eR);
        eR = spat_bq(h->spat_pinna[1][1], rb0[1], rb1[1], rb2[1],
                     ra1[1], ra2[1], eR);
        spat_decorrelate(h, fs, &eL, &eR);

        g_sm = alpha * g_sm + beta * outG;
        const float wetL = (oL + eL) * norm * g_sm;
        const float wetR = (oR + eR) * norm * g_sm;
        mix_sm = alpha * mix_sm + beta * mixTarget;
        stereo[i * 2] = dryL + (wetL - dryL) * mix_sm;
        stereo[i * 2 + 1] = dryR + (wetR - dryR) * mix_sm;
    }

    h->spat_g_sm = (fabsf(g_sm) < 1e-15f) ? 0.0f : g_sm;
    h->spat_mix_sm = spat_clampf(mix_sm, 0.0f, 1.0f);
    h->spat_headazim_sm = head;

    /* R-03（2026-12-11）：同上，双耳路径消费复位请求。 */
    if (h->spat_ag_reset_req.exchange(false, std::memory_order_relaxed)) {
        h->spat_ag_in = h->spat_ag_out = 0.0;
        h->spat_ag_comp = 1.0;
    }

    if (ag && mixTarget > 0.001f) {
        double e = 0.0;
        for (int i = 0; i < frames * 2; ++i) e += (double)stereo[i] * stereo[i];
        const double rout = sqrt(e / (double)(frames * 2) + 1e-12);
        h->spat_ag_in += (rin - h->spat_ag_in) * 0.05;
        h->spat_ag_out += (rout - h->spat_ag_out) * 0.05;
        double desired = 1.0;
        if (h->spat_ag_in > 1e-6 && h->spat_ag_out > 1e-6)
            desired = h->spat_ag_in / h->spat_ag_out;
        desired = (desired < 0.25) ? 0.25 : ((desired > 4.0) ? 4.0 : desired);
        h->spat_ag_comp += (desired - h->spat_ag_comp) * 0.1;
        const float g = (float)h->spat_ag_comp;
        if (g != 1.0f) {
            for (int i = 0; i < frames * 2; ++i) stereo[i] *= g;
        }
    }
}
