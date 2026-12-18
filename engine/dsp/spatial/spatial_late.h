// spatial_late.h — 空间组件自带的双耳晚期 FDN（2026-12-17 Phase 1c）
//
// 设计边界（owner 裁定）：空间音效作为相对独立的组件存在；本晚期 send
// 只在 spatial 内部服务双耳/虚拟声场，不接管混响卡，也不替换离散多声道
// 的 MC FDN。send=0（出厂默认）时完全不运行，保持旧听感/性能。
#pragma once

#include "engine_internal.h"

// 每块预计算延迟长度/阻尼/输入增益，避免逐样本 exp 与除法。
struct SpatialLateCtx {
    int len[auradsp_handle_s::kSpatLateLines];
    float damp;
    float in_gain;
};

void spatial_late_prepare(float fs, float send, SpatialLateCtx* ctx);
// input 为本样本 mono send；静音输入必须恒零输出（RV18-ENG-01）。
void spatial_late_process(auradsp_handle h, const SpatialLateCtx& ctx,
                          float input, float* out_l, float* out_r);
void spatial_late_reset(auradsp_handle h);
