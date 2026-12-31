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

#include "dsp/spatial/spatial_math.h"
#include "dsp/spatial/spatial_room.h"
#include "dsp/spatial/spatial_late.h"
#include "dsp/spatial/spatial_hrtf.h"

// 本文件只保留渲染编排（虚拟 5.0 / 多声道双耳）；数学、HRTF 邻域与房间
// 镜像源分别拆分到 dsp/spatial/ 下的独立模块（2026-12-17 空间升级 §4）。
static constexpr int kItdLen = auradsp_handle_s::kSpatItdLen;
static constexpr int kHistLen = auradsp_handle_s::kSpatHistLen;
static constexpr int kSpatImgMax = 12;  // B3c 镜像源上限（与 spatial_room 一致）
static constexpr float kSpatDeg[5] = {-30.0f, 0.0f, 30.0f, -110.0f, 110.0f};
static constexpr float kPiF = 3.14159265358979f;

static_assert(sizeof(kSpatDeg) / sizeof(kSpatDeg[0]) <=
                  auradsp_handle_s::kSpatSpk,
              "stereo speaker table must fit handle state");

static inline float spat_read_delay(const float* ring, int pos, float delay) {
    /* RV18-ENG-22（2026-12-21）：delay 非有限 / 越界时 (int) 转换是 UB、下标
     * 越界。正常来源 spatial_itd_samples 已钳在 [0, len-1]；这里兜底。 */
    delay = spat_clampf(delay, 0.0f, (float)(kItdLen - 1));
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
                                      int hrir_index, int hrir_taps,
                                      float& out_l, float& out_r) {
    /* Phase 2：导入 HRIR 时，IR 自带 ITD/耳廓/头影，直接卷积并跳过参数化
     * ITD/pinna；无 profile 时走原参数模型。 */
    if (hrir_index >= 0) {
        /* [PATCHED-AuraDSP P-124] RV18-ENG-17：taps 由块首取一次传入；
         * 卷积拆成「不回绕段 + 回绕段」两段，去掉逐 tap 的 while 回绕
         * 分支（求和顺序与旧实现逐项一致，结果逐位不变）。 */
        const int taps = hrir_taps;
        const int max_taps = auradsp_handle_s::kHrtfMaxTaps;
        float* hist = h->hrtf_hist[source];
        const float* hl = h->hrtf_l[hrir_index];
        const float* hr = h->hrtf_r[hrir_index];
        int pos = h->hrtf_hist_pos[source];
        hist[pos] = m;
        float l = 0.0f, r = 0.0f;
        int t = 0;
        for (; t <= pos && t < taps; ++t) {
            const float v = hist[pos - t];
            l += v * hl[t];
            r += v * hr[t];
        }
        for (; t < taps; ++t) {
            const float v = hist[pos - t + max_taps];
            l += v * hl[t];
            r += v * hr[t];
        }
        pos = (pos + 1 >= max_taps) ? 0 : pos + 1;
        h->hrtf_hist_pos[source] = pos;
        out_l += l;
        out_r += r;
        return;
    }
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
 * Schroeder 全通（实现在 spatial_math.h）：左右耳不同延迟、两级串联。 */
struct SpatApLens {
    int nl[2];
    int nr[2];
};

/* [PATCHED-AuraDSP P-124] RV18-ENG-17：延迟长度只依赖 fs，块首算一次；
 * 旧实现每样本每级各做一次浮点除法与取整。 */
static inline SpatApLens spat_ap_lens(float fs) {
    static const float kMsL[2] = {1.7f, 3.1f};
    static const float kMsR[2] = {2.3f, 4.1f};
    SpatApLens lens{};
    for (int stage = 0; stage < 2; ++stage) {
        int nl = (int)(kMsL[stage] * fs / 1000.0f + 0.5f);
        int nr = (int)(kMsR[stage] * fs / 1000.0f + 0.5f);
        if (nl < 1) nl = 1;
        if (nr < 1) nr = 1;
        if (nl >= auradsp_handle_s::kSpatApMax)
            nl = auradsp_handle_s::kSpatApMax - 1;
        if (nr >= auradsp_handle_s::kSpatApMax)
            nr = auradsp_handle_s::kSpatApMax - 1;
        lens.nl[stage] = nl;
        lens.nr[stage] = nr;
    }
    return lens;
}

static inline void spat_decorrelate(auradsp_handle h, const SpatApLens& lens,
                                    float* l, float* r) {
    const float g = 0.55f;
    for (int stage = 0; stage < 2; ++stage) {
        *l = spat_ap_tick(h->spat_ap_buf[0][stage], h->spat_ap_pos[0][stage],
                          lens.nl[stage], g, *l);
        *r = spat_ap_tick(h->spat_ap_buf[1][stage], h->spat_ap_pos[1][stage],
                          lens.nr[stage], g, *r);
    }
}

struct SpatialHeadPose {
    float head;
    float pitch;
    float roll;
};

/* 声像运动：0=固定 0°；1=头部跟随（手动/OpenTrack yaw/pitch/roll，块级
 * 15ms 平滑）；2=3D 环绕（引擎按 °/s 旋转方位，并叠加 ±18° 仰角摆动）。
 * 3D 环绕不读外部头部参数，避免和跟踪器抢同一姿态。 */
static inline SpatialHeadPose spat_update_motion_pose(auradsp_handle h,
                                                      int frames, float fs) {
    SpatialHeadPose p{0.0f, 0.0f, 0.0f};
    const int motion = h->p.spatial_motion.load(std::memory_order_relaxed);
    if (motion == 0) {
        h->spat_headazim_sm = 0.0f;
        h->spat_headpitch_sm = 0.0f;
        h->spat_headroll_sm = 0.0f;
        return p;
    }
    if (motion == 2) {
        /* 2026-12-18：有符号角速度，负值反向环绕（相位累计已兼容负值）。 */
        const float speed = spat_clampf(
            h->p.spatial_motion_speed.load(std::memory_order_relaxed),
            -180.0f, 180.0f);
        double phase = h->spat_motion_phase +
                       (double)speed * (double)frames / (double)fs;
        phase = std::fmod(phase, 360.0);
        if (phase < 0.0) phase += 360.0;
        h->spat_motion_phase = phase;
        p.head = spat_wrap_deg((float)phase);
        p.pitch = 18.0f * sinf((float)phase * kPiF / 180.0f);
        p.roll = 0.0f;
        h->spat_headazim_sm = p.head;
        h->spat_headpitch_sm = p.pitch;
        h->spat_headroll_sm = 0.0f;
        return p;
    }
    const float headTarget = spat_clampf(
        h->p.spatial_headazim.load(std::memory_order_relaxed), -180.0f, 180.0f);
    const float pitchTarget = spat_clampf(
        h->p.spatial_headpitch.load(std::memory_order_relaxed), -80.0f, 80.0f);
    const float rollTarget = spat_clampf(
        h->p.spatial_headroll.load(std::memory_order_relaxed), -80.0f, 80.0f);
    const float alpha = expf(-(float)frames / (0.015f * fs));
    float head = h->spat_headazim_sm;
    if (!(head == head)) head = headTarget;
    head = alpha * head +
           (1.0f - alpha) * spat_shortest_target(head, headTarget);
    head = spat_wrap_deg(head);
    float pitch = h->spat_headpitch_sm;
    if (!(pitch == pitch)) pitch = pitchTarget;
    pitch = alpha * pitch + (1.0f - alpha) * pitchTarget;
    float roll = h->spat_headroll_sm;
    if (!(roll == roll)) roll = rollTarget;
    roll = alpha * roll + (1.0f - alpha) * rollTarget;
    h->spat_headazim_sm = head;
    h->spat_headpitch_sm = pitch;
    h->spat_headroll_sm = roll;
    p.head = head;
    p.pitch = pitch;
    p.roll = roll;
    return p;
}

/* 开关切换 / 拓扑变更时调用：清空全部 RT 状态，避免残留瞬态。
 * [PATCHED-AuraDSP P-047] L-02：改由 **音频线程** 调用（reset_channel_state_rt
 * 在 auradsp_process 入口消费 reset_req 时执行）—— 原先由控制线程直调，
 * 与 RT 正在使用这些状态并发 ⇒ 数据竞争。本函数只做 memset + 标量写，
 * RT 安全（无分配、无锁、无 IO）。 */
void spatial_reset(auradsp_handle h) {
    if (!h) return;
    spatial_hrtf_reset_history(h);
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
    h->spat_headpitch_sm = spat_clampf(
        h->p.spatial_headpitch.load(std::memory_order_relaxed), -80.0f, 80.0f);
    h->spat_headroll_sm = spat_clampf(
        h->p.spatial_headroll.load(std::memory_order_relaxed), -80.0f, 80.0f);
    h->spat_air_lp[0] = h->spat_air_lp[1] = 0.0f;
    h->spat_motion_phase = 0.0;
    spatial_late_reset(h);
}


void spatial_process(auradsp_handle h, float* io, int frames) {
    if (!h || !io || frames <= 0) return;
    /* 2026-12-18（审查 M-8）：HRIR 提交/清除统一由 process_impl 块首消费；
     * 此处不再调用，避免 spatial.enable=0 时导入永不生效或双消费。 */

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
    const float distTarget = spat_clampf(
        h->p.spatial_distance.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float lateSend = spat_clampf(
        h->p.spatial_late_send.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const bool lateOn = lateSend > 0.001f;
    SpatialLateCtx lateCtx{};
    if (lateOn) spatial_late_prepare(fs, lateSend, &lateCtx);

    // 声像运动：0=固定 0°、1=头部跟随（手动/外部 yaw/pitch/roll）、
    // 2=3D 环绕（引擎内按速度旋转，带仰角摆动，不依赖外部跟踪）。
    const SpatialHeadPose pose = spat_update_motion_pose(h, frames, fs);
    const float head = pose.head;
    const float pitch = pose.pitch;
    const float roll = pose.roll;

    // 每源方位（已应用头旋转）
    float srcDeg[5];
    float nearRWeight[5];
    for (int s = 0; s < 5; ++s) {
        srcDeg[s] = spat_wrap_deg(kSpatDeg[s] * width - head);
        nearRWeight[s] = 0.5f + 0.5f * sinf(srcDeg[s] * kPiF / 180.0f);
    }
    const bool hrirOn =
        h->p.spatial_hrtf.load(std::memory_order_relaxed) != 0 &&
        h->hrtf_active_count.load(std::memory_order_relaxed) > 0;
    const float hrirEl = spat_clampf(elev - pitch, -90.0f, 90.0f);
    int hrirIdx[5];
    for (int s = 0; s < 5; ++s) {
        int idx = 0;
        hrirIdx[s] = (hrirOn && spatial_hrtf_pick(h, srcDeg[s], hrirEl, &idx))
                         ? idx : -1;
    }

    // 每源 ITD / ILD 系数
    // 2026-12-31 标定：farGain 线性斜率由 0.5（−6.02dB）改为 1−10^(−10/20)≈0.6838。
    const float farSlope = 1.0f - powf(10.0f, -kSpatFarGainDb / 20.0f);
    float itdSamp[5];
    float farGain[5];
    float farLpA[5];
    for (int s = 0; s < 5; ++s) {
        const float deg = srcDeg[s];
        itdSamp[s] = spatial_itd_samples(deg, fs);

        const float ax = spat_clampf(fabsf(deg) / 90.0f, 0.0f, 1.0f);
        farGain[s] = 1.0f - farSlope * ax;  // 远耳端 −kSpatFarGainDb（90° 处）

        const float fc = spatial_far_ear_fc(deg);
        farLpA[s] = 1.0f - expf(-2.0f * kPiF * fc / fs);
    }

    // 每源/每耳方向 pinna：stage0 前后向，stage1 仰角 notch 移动
    float pb0[5][2][2], pb1[5][2][2], pb2[5][2][2];
    float pa1[5][2][2], pa2[5][2][2];
    for (int s = 0; s < 5; ++s) {
        const float deg = srcDeg[s];
        /* Phase 1：俯仰参与每源仰角线索（elev - head pitch），不再只改
         * 全局限波；stage1 的 notch 随源仰角移动（幅度仍受 elev 范围约束）。 */
        const float evS = spat_clampf((elev - pitch) / 30.0f, -1.0f, 1.0f);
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

            const float fc1 = 7200.0f + 2600.0f * evS;
            const float g1 = -2.2f * (0.7f + 0.3f * fabsf(evS));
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
    /* [PATCHED-AuraDSP P-124] RV18-ENG-17：块内不变量提出逐样本循环
     * （roll/distTarget/fs 均块级常量；旧实现每样本一次 sinf/expf）。 */
    const int hrirTaps = h->hrtf_active_taps.load(std::memory_order_relaxed);
    const SpatApLens apLens = spat_ap_lens(fs);
    const float rollTilt = sinf(roll * kPiF / 180.0f) * 0.5f;
    const bool airOn = distTarget > 0.001f;
    const float airFc = 8000.0f * (1.0f - 0.75f * distTarget);
    const float airA = airOn ? 1.0f - expf(-2.0f * kPiF * airFc / fs) : 0.0f;
    const float airG = 1.0f / (1.0f + 0.6f * distTarget);

    for (int i = 0; i < frames; ++i) {
        const float inL = io[i * 2], inR = io[i * 2 + 1];
        /* Phase 1b：被动矩阵改进——中置从 (L+R)/2 提取并从左右前置扣除，
         * 环绕改用差信号 (L−R)/2（反相）而不是直接复制 L/R。这样：
         *   · 单声道 L=R 时两环绕互相抵消，不会把整首歌塞进后方；
         *   · 前置+中置的和仍为 L+R（单声道兼容不丢能量）；
         *   · 环绕与前置天然去相关，不再产生“双重声像”。 */
        const float mid = 0.5f * (inL + inR);
        const float diff = 0.5f * (inL - inR);
        const float mC = mid * center;
        const float fl = inL - 0.5f * mC;
        const float fr = inR - 0.5f * mC;
        const float ls = diff * 0.7f;
        const float rs = -ls;
        const float mSpk[5] = {fl, mC, fr, ls, rs};
        float oL = 0.0f, oR = 0.0f;

        for (int s = 0; s < 5; ++s) {
            spat_render_source(h, s, mSpk[s], srcDeg[s], itdSamp[s],
                               farGain[s], farLpA[s], &pb0[s][0][0],
                               &pb1[s][0][0], &pb2[s][0][0],
                               &pa1[s][0][0], &pa2[s][0][0], hrirIdx[s],
                               hrirTaps, oL, oR);
        }

        // B3c 镜像源早期反射（mono 下混历史；tap 由房间几何逐块解出）
        float eL = 0.0f, eR = 0.0f;
        const float monoSend = 0.5f * (inL + inR);
        h->spat_hist[h->spat_hist_pos] = monoSend;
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
        spat_decorrelate(h, apLens, &eL, &eR);
        if (lateOn) {
            float lateL = 0.0f, lateR = 0.0f;
            spatial_late_process(h, lateCtx, monoSend, &lateL, &lateR);
            eL += lateL;
            eR += lateR;
        }

        g_sm = alpha * g_sm + beta * outG;
        float wetL = (oL + eL) * spat_norm * g_sm;
        float wetR = (oR + eR) * spat_norm * g_sm;
        /* Phase 1：头部侧倾近似为双耳增益倾斜；虚拟源距离产生 1/d 衰减
         * 与空气吸收低通（dist=0 时完全旁路，保持旧听感）。 */
        wetL *= (1.0f - rollTilt);
        wetR *= (1.0f + rollTilt);
        if (airOn) {
            h->spat_air_lp[0] += airA * (wetL - h->spat_air_lp[0]);
            h->spat_air_lp[1] += airA * (wetR - h->spat_air_lp[1]);
            wetL = h->spat_air_lp[0];
            wetR = h->spat_air_lp[1];
            wetL *= airG;
            wetR *= airG;
        }

        mix_sm = alpha * mix_sm + beta * mixTarget;
        io[i * 2] = inL + (wetL - inL) * mix_sm;
        io[i * 2 + 1] = inR + (wetR - inR) * mix_sm;
    }

    h->spat_g_sm = (fabsf(g_sm) < 1e-15f) ? 0.0f : g_sm;
    h->spat_mix_sm = spat_clampf(mix_sm, 0.0f, 1.0f);
    h->spat_headazim_sm = head;
    h->spat_headpitch_sm = pitch;
    h->spat_headroll_sm = roll;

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
    /* 2026-12-18（审查 M-8）：提交消费已上提到 process_impl 块首。 */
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

    const float distTarget = spat_clampf(
        h->p.spatial_distance.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const float lateSend = spat_clampf(
        h->p.spatial_late_send.load(std::memory_order_relaxed), 0.0f, 1.0f);
    const bool lateOn = lateSend > 0.001f;
    SpatialLateCtx lateCtx{};
    if (lateOn) spatial_late_prepare(fs, lateSend, &lateCtx);
    const SpatialHeadPose pose = spat_update_motion_pose(h, frames, fs);
    const float head = pose.head;
    const float pitch = pose.pitch;
    const float roll = pose.roll;

    const int nsrc = (ch > auradsp_handle_s::kSpatSpk)
                         ? auradsp_handle_s::kSpatSpk : ch;
    const int layout = h->active_layout.load(std::memory_order_relaxed);
    const SpeakerLayoutV2 ly = layout_v2_for(ch, layout);
    float srcDeg[8];
    float srcElev[8];
    float nearRWeight[8];
    for (int c = 0; c < nsrc; ++c) {
        float base = 0.0f;
        float baseEl = elev - pitch;
        if (c == ly.fl) base = -30.0f;
        else if (c == ly.fr) base = 30.0f;
        else if (c == ly.c) base = 0.0f;
        else if (c == ly.lfe) base = 0.0f;
        else if (c == ly.sl) base = -110.0f;
        else if (c == ly.sr) base = 110.0f;
        else if (c == ly.bl) base = -150.0f;
        else if (c == ly.br) base = 150.0f;
        else if (c == ly.tfl) { base = -30.0f; baseEl = 30.0f + elev - pitch; }
        else if (c == ly.tfr) { base = 30.0f; baseEl = 30.0f + elev - pitch; }
        else if (c == ly.bc) base = 180.0f;
        srcDeg[c] = spat_wrap_deg((c == ly.c) ? -head : base * width - head);
        srcElev[c] = spat_clampf(baseEl, -90.0f, 90.0f);
        nearRWeight[c] = 0.5f + 0.5f * sinf(srcDeg[c] * kPiF / 180.0f);
    }
    const bool hrirOn =
        h->p.spatial_hrtf.load(std::memory_order_relaxed) != 0 &&
        h->hrtf_active_count.load(std::memory_order_relaxed) > 0;
    int hrirIdx[8];
    for (int c = 0; c < nsrc; ++c) {
        int idx = 0;
        hrirIdx[c] = (hrirOn &&
                      spatial_hrtf_pick(h, srcDeg[c], srcElev[c], &idx))
                         ? idx : -1;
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
    for (int c = 0; c < nsrc; ++c) {
        const float deg = srcDeg[c];
        const float evS = spat_clampf(srcElev[c] / 30.0f, -1.0f, 1.0f);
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
            const float fc1 = 7200.0f + 2600.0f * evS;
            const float g1 = -2.2f * (0.7f + 0.3f * fabsf(evS));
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
    /* [PATCHED-AuraDSP P-124] RV18-ENG-17：同 stereo 路径，块内不变量外提。 */
    const int hrirTaps = h->hrtf_active_taps.load(std::memory_order_relaxed);
    const SpatApLens apLens = spat_ap_lens(fs);
    const float rollTilt = sinf(roll * kPiF / 180.0f) * 0.5f;
    const bool airOn = distTarget > 0.001f;
    const float airFc = 8000.0f * (1.0f - 0.75f * distTarget);
    const float airA = airOn ? 1.0f - expf(-2.0f * kPiF * airFc / fs) : 0.0f;
    const float airG = 1.0f / (1.0f + 0.6f * distTarget);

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
            else if (c == ly.tfl) { dryL += s * 0.70710678f; monoSend += 0.5f * s; }
            else if (c == ly.tfr) { dryR += s * 0.70710678f; monoSend += 0.5f * s; }

            const float m = (c == ly.c) ? s * cGain : s;
            spat_render_source(h, c, m, srcDeg[c], itdSamp[c],
                               farGain[c], farLpA[c], &pb0[c][0][0],
                               &pb1[c][0][0], &pb2[c][0][0],
                               &pa1[c][0][0], &pa2[c][0][0], hrirIdx[c],
                               hrirTaps, oL, oR);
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
        spat_decorrelate(h, apLens, &eL, &eR);
        if (lateOn) {
            float lateL = 0.0f, lateR = 0.0f;
            spatial_late_process(h, lateCtx, monoSend, &lateL, &lateR);
            eL += lateL;
            eR += lateR;
        }

        g_sm = alpha * g_sm + beta * outG;
        float wetL = (oL + eL) * norm * g_sm;
        float wetR = (oR + eR) * norm * g_sm;
        wetL *= (1.0f - rollTilt);
        wetR *= (1.0f + rollTilt);
        if (airOn) {
            h->spat_air_lp[0] += airA * (wetL - h->spat_air_lp[0]);
            h->spat_air_lp[1] += airA * (wetR - h->spat_air_lp[1]);
            wetL = h->spat_air_lp[0];
            wetR = h->spat_air_lp[1];
            wetL *= airG;
            wetR *= airG;
        }
        mix_sm = alpha * mix_sm + beta * mixTarget;
        stereo[i * 2] = dryL + (wetL - dryL) * mix_sm;
        stereo[i * 2 + 1] = dryR + (wetR - dryR) * mix_sm;
    }

    h->spat_g_sm = (fabsf(g_sm) < 1e-15f) ? 0.0f : g_sm;
    h->spat_mix_sm = spat_clampf(mix_sm, 0.0f, 1.0f);
    h->spat_headazim_sm = head;
    h->spat_headpitch_sm = pitch;
    h->spat_headroll_sm = roll;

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
