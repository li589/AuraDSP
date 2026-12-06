/*
 * DataPlaneLimits.h — 效果库数据面的纯计算规则（2026-12-05，五域审查 T2）。
 *
 * 无 Android 依赖，可被主机侧夹具直接编译断言（见
 * test/smoke/smoke_android_hal_contract.py）。AidlEffectBase 的数据面只用
 * 这两个函数决定「工作缓冲多大」与「一次读多少」，规则只此一处。
 *
 * 背景：输入/输出 FMQ 按 2x 容量建立（漏掉一个周期后下一拍自愈），而工作
 * 缓冲此前只有 1x；漏拍时可读量达到 2x，min(可读, 可写) 直接读进 1x 缓冲
 * 即堆溢出。现在两条独立约束同时成立：
 *   1. 工作缓冲 = max(输入, 输出) 的 2 倍，与 FMQ 容量一致，可读/可写永不出界；
 *   2. 单次引擎调用不超过引擎单块上限（open 时交给引擎的帧数 × 声道数）——
 *      引擎对超出 max_block 的帧只处理前段并把尾部清零，分块才不丢音频。
 */
#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>

namespace jamesdsp::registrar {

/* 引擎单块帧数上限，与 auradsp_create 的 max_block_frames 上限一致：
 * 超过它引擎拒绝创建，这里提前拒绝以免先做一次无意义的巨额分配。 */
inline constexpr int32_t kDataPlaneMaxFrames = 16384;

/*
 * 工作缓冲容量。inFrames/outFrames ≤ 0 时按 0 处理（调用方已兜底）。
 * 越界（帧数超上限或声道数不在 1..8）返回 false 且不写出参。
 *   *workFloats       = max(inFrames*inCh, outFrames*outCh) * 2
 *   *engineBlockFloats = inFrames*inCh（单次引擎调用的 float 数上限）
 */
inline bool dataPlaneWorkFloats(int32_t inFrames, int32_t outFrames, int inCh, int outCh,
                                size_t* workFloats, size_t* engineBlockFloats) {
    if (!workFloats || !engineBlockFloats) return false;
    if (inFrames <= 0 || outFrames <= 0 || inFrames > kDataPlaneMaxFrames ||
        outFrames > kDataPlaneMaxFrames) {
        return false;
    }
    if (inCh < 1 || inCh > 8 || outCh < 1 || outCh > 8) return false;
    const size_t inFloats = static_cast<size_t>(inFrames) * static_cast<size_t>(inCh);
    const size_t outFloats = static_cast<size_t>(outFrames) * static_cast<size_t>(outCh);
    *engineBlockFloats = inFloats;
    *workFloats = std::max(inFloats, outFloats) * 2u;
    return true;
}

/*
 * 一次循环迭代的读取量（float 数）：整帧、不超过工作缓冲、不超过引擎单块上限。
 * channels == 0 视为调用方违约，返回 0 让调用方退出循环而不是除零。
 */
inline size_t dataPlaneChunkFloats(size_t inAvail, size_t outRoom, size_t workFloats,
                                   size_t engineBlockFloats, size_t channels) {
    if (channels == 0) return 0;
    size_t chunk = std::min(inAvail, outRoom);
    const size_t cap = std::min(workFloats, engineBlockFloats);
    if (chunk > cap) chunk = cap;
    return chunk - chunk % channels;
}

}  // namespace jamesdsp::registrar
