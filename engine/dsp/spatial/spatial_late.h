// spatial_late.h — 空间组件自带的双耳晚期 FDN（2026-12-17 Phase 1c）
//
// 设计边界（owner 裁定）：空间音效作为相对独立的组件存在；本晚期 send
// 只在 spatial 内部服务双耳/虚拟声场，不接管混响卡，也不替换离散多声道
// 的 MC FDN。send=0（出厂默认）时完全不运行，保持旧听感/性能。
#pragma once

#include "engine_internal.h"

void spatial_late_process(auradsp_handle h, float fs, float send,
                          float* out_l, float* out_r);
void spatial_late_reset(auradsp_handle h);
