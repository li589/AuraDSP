// spatial_math.cpp — 对外可见的 HRTF 邻域函数（2026-12-17 空间升级 §4）
//
// 这些函数在 engine_internal.h 中声明、被 dsp_boundary_test 直接链接，
// 因此保持非 inline 定义以保留导出符号；纯内联原语见 spatial_math.h。
#include "dsp/spatial/spatial_math.h"

float spatial_itd_samples(float degrees, float sample_rate) {
    const float absolute = std::fabs(spat_wrap_deg(degrees));
    const float folded = std::fmin(absolute, 180.0f - absolute);
    const float th = folded * kSpatPi / 180.0f;
    const float d = kSpatHeadRadius / kSpatSoundSpeed *
                    (th + std::sin(th)) * sample_rate;
    return spat_clampf(d, 0.0f, (float)(auradsp_handle_s::kSpatItdLen - 1));
}

float spatial_far_ear_fc(float degrees) {
    /* ENG-02（2026-12-12 已修）：degrees in, degrees out。旧式把 110° 误换成
     * 弧度（1.92）导致 |deg|>1.92° 远耳低通恒定 2500Hz；这里保持度口径。
     * 2026-12-31 标定：fc@110° 由 2500 改为 kSpatFarLpMinHz（5000）。 */
    const float ax2 = spat_clampf(std::fabs(degrees) / 110.0f, 0.0f, 1.0f);
    const float fcMin = spat_clampf(kSpatFarLpMinHz, 1500.0f, 8000.0f);
    return spat_clampf(8000.0f - (8000.0f - fcMin) * ax2, 1500.0f, 8000.0f);
}

void spatial_pinna_peak(float degrees, float far_weight,
                        float* frequency, float* gain_db) {
    const float t = spat_clampf((std::fabs(degrees) - 75.0f) / 30.0f, 0.0f, 1.0f);
    const float rear = t * t * (3.0f - 2.0f * t);
    *frequency = 8200.0f + 2300.0f * rear;
    *gain_db = 2.2f - kSpatRearAttenDb * rear - spat_clampf(far_weight, 0.0f, 1.0f);
}
