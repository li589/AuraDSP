// spatial_room.h — 矩形房间镜像源早期反射（2026-12-17 空间升级 §4）
//
// 从 dsp_spatial.cpp 拆出的纯几何模块：给定采样率/room/头部朝向，解出
// 2 阶 shoebox 镜像 tap 列表（延迟 = 镜像距离/声速，左右耳增益由连续
// 头影给出）。与直达声共用同一坐标系，由渲染编排逐块调用。
#pragma once

#include "engine_internal.h"

// 计算镜像源 tap；返回写入数量（<= cap）。实现见 spatial_room.cpp。
int spat_image_taps(float sample_rate, float room, float head,
                    SpatialImageTap* taps, int cap);
