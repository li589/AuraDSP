// spatial_math.h — 空间渲染共用纯函数（2026-12-17 空间升级 §4 拆分）
//
// 只放无状态/无 handle 依赖的数学与滤波器原语：角度、PEQ/双二阶、全通。
// 有状态的每源渲染内核仍留在 dsp_spatial.cpp；房间镜像源在 spatial_room.*。
#pragma once

#include <cmath>

#include "engine_internal.h"

static constexpr float kSpatHeadRadius = 0.0875f;  // 头半径（m）
static constexpr float kSpatSoundSpeed = 343.0f;   // 声速（m/s）
static constexpr float kSpatPi = 3.14159265358979f;

/* 2026-12-31 受控标定（docs/20-执行/空间音频测试资产工具套件与HRIR导入包-2026-12-31.md §8.6）：
 * 以 8 套密集 SOFA 为参考、只调远耳增益/远耳低通/后向耳廓衰减三自由度网格搜索得到。
 * 标定前：far_gain 6.02 dB（1−0.5·ax）、far_lp_min 2500 Hz、rear_atten 6.2 dB。
 * 标定后：far_gain 10 dB、far_lp_min 5000 Hz、rear_atten 0 dB（rear 仅保留峰值频率迁移）。 */
static constexpr float kSpatFarGainDb = 10.0f;      // 90° 远耳增益衰减 dB
static constexpr float kSpatFarLpMinHz = 5000.0f;   // ≥110° 远耳一阶低通截止 Hz
static constexpr float kSpatRearAttenDb = 0.0f;     // 后向耳廓峰衰减 dB

inline float spat_clampf(float v, float lo, float hi) {
    /* RV18-ENG-22（2026-12-21）：NaN 走两条比较都为假会原样透传，随后进
     * (int) 转换是 UB。按 std::max/min 的口径落到下界。 */
    if (std::isnan(v)) return lo;
    return v < lo ? lo : (v > hi ? hi : v);
}

inline float spat_wrap_deg(float deg) {
    /* RV18-ENG-22（2026-12-21）：±Infinity 减 360 永远不变，while 永不退出；
     * 巨大有限值也要减到天荒地老。非有限按 0°；在域内直接返回（逐块热路径
     * 不进 libm），域外用 fmod 一步折回（fmod 精确，结果与连减一致）。 */
    if (!std::isfinite(deg)) return 0.0f;
    if (deg >= -180.0f && deg <= 180.0f) return deg;
    deg = std::fmod(deg, 360.0f);
    if (deg > 180.0f) deg -= 360.0f;
    else if (deg < -180.0f) deg += 360.0f;
    return deg;
}

/* 远耳线性增益（1.0 → 90° 处 10^(-kSpatFarGainDb/20)）；立体声与多声道双耳
 * 两条路径共用，避免常量各写一份（2026-12-31 标定后统一）。 */
inline float spatial_far_gain(float degrees) {
    const float ax = spat_clampf(std::fabs(degrees) / 90.0f, 0.0f, 1.0f);
    const float slope = 1.0f - std::pow(10.0f, -kSpatFarGainDb / 20.0f);
    return 1.0f - slope * ax;
}

/* ENG-19 / BUG-S06：角度平滑必须走最短弧。直接对 ±180° 两侧目标做线性
 * 平滑会让 179°→−179° 穿过 0° 扫一整圈；先折到与当前值差最小的等价角。 */
inline float spat_shortest_target(float current, float target) {
    return current + spat_wrap_deg(target - current);
}

/* RBJ peaking 系数（每块现算；fs 相关，控制线程无法预计算）。 */
inline void spat_peaking(float fs, float fc, float q, float dbg,
                         float* b0, float* b1, float* b2,
                         float* a1, float* a2) {
    fc = spat_clampf(fc, 20.0f, fs * 0.45f);
    const float w0 = 2.0f * kSpatPi * fc / fs;
    const float c = std::cos(w0);
    const float s = std::sin(w0);
    const float a = std::pow(10.0f, dbg / 40.0f);
    const float alpha = s / (2.0f * q);
    const float a0 = 1.0f + alpha / a;
    *b0 = (1.0f + alpha * a) / a0;
    *b1 = (-2.0f * c) / a0;
    *b2 = (1.0f - alpha * a) / a0;
    *a1 = (-2.0f * c) / a0;
    *a2 = (1.0f - alpha / a) / a0;
}

/* DF1 biquad；state = {x1,x2,y1,y2}。 */
inline float spat_bq(float* st, float b0, float b1, float b2,
                     float a1, float a2, float x) {
    const float y = b0 * x + b1 * st[0] + b2 * st[1]
                    - a1 * st[2] - a2 * st[3];
    st[1] = st[0];
    st[0] = x;
    st[3] = st[2];
    st[2] = y;
    return y;
}

/* Schroeder 全通：H(z)=(-g+z^-D)/(1-gz^-D)，幅频恒 1，只改相位/瞬态。 */
inline float spat_ap_tick(float* buf, int& pos, int len, float g, float x) {
    const float z = buf[pos];
    const float y = z - g * x;
    buf[pos] = x + g * y;
    if (++pos >= len) pos = 0;
    return y;
}
