// spatial_hrtf.h — 用户导入 HRIR 的音频线程侧接口（2026-12-17 Phase 2）
//
// 控制线程通过 auradsp_hrtf_load 重采样到引擎采样率后写 staging
// （RV27-B-09）；音频线程在块边界只做整行拷贝换入 active。
// DSP 侧只读 active，按方向最近邻选取 IR。
#pragma once

#include "engine_internal.h"

// 块边界消费提交/清除请求；无可做时仅一次原子探测。
void spatial_hrtf_commit_pending(auradsp_handle h);
// 清空逐源卷积历史（不动已导入的 profile）。
void spatial_hrtf_reset_history(auradsp_handle h);
// 选取最近方向；返回 false 表示无可用 profile。
bool spatial_hrtf_pick(auradsp_handle h, float az, float el, int* out_index);
