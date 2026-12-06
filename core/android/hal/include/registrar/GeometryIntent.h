/*
 * GeometryIntent.h — 几何命名参数的纯规则（2026-12-06，P1 §4.6/§4.5）。
 *
 * 无 Android 依赖，可被主机侧夹具直接编译断言（见
 * test/smoke/smoke_android_hal_contract.py）。AidlEffectBase 只在这里决定
 * 「这条 named 参数是不是几何请求、能不能放行」，规则只此一处。
 *
 * 背景：数据面宽度与两条 FMQ 容量在 open() 时分配，运行期不可变；因此
 * channels.count 一律拒（只能等框架重开会话），只有 channels.mode 0/1 可以在
 * 块边界重钉几何（request_geometry 只发布 pending 代，不重建引擎）。
 */
#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>

namespace jamesdsp::registrar {

enum class GeometryParamKind {
    kOther = 0,
    kMode = 1,   /* 允许在原宽度上切 0/1 */
    kCount = 2,  /* 恒拒：宽度由 open() 钉死 */
};

inline GeometryParamKind geometryParamKind(const char* id) {
    if (!id) return GeometryParamKind::kOther;
    if (std::strcmp(id, "channels.mode") == 0) return GeometryParamKind::kMode;
    if (std::strcmp(id, "channels.count") == 0) return GeometryParamKind::kCount;
    return GeometryParamKind::kOther;
}

/* 载荷必须是单个 int32（引擎参数面同口径：4 字节定长）。 */
inline bool geometryPayloadOk(size_t bytes) { return bytes == sizeof(int32_t); }

/* mode 合法 ⇔ 值 ∈{0,1} 且会话已打开（openedChannels 是 open() 钉死的宽度）。
 * 未打开（0）时任何几何请求都无意义：没有块可以重钉。 */
inline bool geometryModeAllowed(int32_t mode, int openedChannels) {
    return openedChannels > 0 && (mode == 0 || mode == 1);
}

}  // namespace jamesdsp::registrar
