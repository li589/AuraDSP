// spatial_room.cpp — 矩形房间镜像源早期反射实现（2026-12-17 空间升级 §4）
#include "dsp/spatial/spatial_room.h"

#include <cmath>

#include "dsp/spatial/spatial_math.h"

namespace {
constexpr int kSpatImgMax = 12;  // 1 阶 4 + 2 阶同轴 4 + 2 阶对角 4
}  // namespace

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
    ix[n] = 0.0f; iy[n] = ey - 4.0f * hy;  ord[n++] = 2;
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
        const float dist = std::sqrt(ix[k] * ix[k] + iy[k] * iy[k]);
        int off = (int)(dist / kSpatSoundSpeed * fs + 0.5f);
        if (off < 1) off = 1;
        if (off >= auradsp_handle_s::kSpatHistLen)
            off = auradsp_handle_s::kSpatHistLen - 1;
        const float az = spat_wrap_deg(
            std::atan2(ix[k], iy[k]) * 180.0f / kSpatPi - head);
        const float s = std::sin(az * kSpatPi / 180.0f);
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
