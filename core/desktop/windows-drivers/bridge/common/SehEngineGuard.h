// SehEngineGuard.h — 原生引擎调用 SEH 守卫（WIN-04）。
//
// 背景：插件槽已有逐槽 SEH 闩锁，但 ASIO 泵、ASIO/VAIO/VM 桥 sink 与
// 控制面直接调用引擎（含原生 DSP／EEL）时没有守卫；引擎内 AV 会直接
// 杀掉 DAW/App。本头提供只含 POD 局部量的自由函数包装，MSVC 下用
// __try/__except 捕获硬件异常并返回 -1，调用方据此置故障闩锁并转
// 直通/静音，绝不再进已故障引擎。非 MSVC 无 SEH，直接调用。
#pragma once

#include <windows.h>

#include "auradsp_engine.h"

namespace aura_seh {

using FnProcess = void(__cdecl*)(void*, const float*, float*, int);
using FnProcessGeometry = int(__cdecl*)(void*, const float*, float*, int,
                                        const auradsp_geometry*);
using FnGetActiveGeometry = int(__cdecl*)(void*, auradsp_geometry*);
using FnGetActiveGeometryStatus = auradsp_status(__cdecl*)(void*, auradsp_geometry*);
using FnSetParam = int(__cdecl*)(void*, const char*, const void*, unsigned int);
using FnGetParam = int(__cdecl*)(void*, const char*, void*, unsigned int);
using FnVizRead = int(__cdecl*)(void*, void*, int);
using FnPcmRead = unsigned int(__cdecl*)(void*, float*, unsigned int);
using FnDestroy = void(__cdecl*)(void*);

// 返回值：1 = 成功，0 = 引擎返回失败，-1 = SEH 异常。
inline int ProcessGeometry(FnProcessGeometry fn, void* eng, const float* in,
                           float* out, int frames,
                           const auradsp_geometry* expected) {
#if defined(_MSC_VER)
    __try {
        return fn(eng, in, out, frames, expected) == AURADSP_OK ? 1 : 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    return fn(eng, in, out, frames, expected) == AURADSP_OK ? 1 : 0;
#endif
}

// 返回值：1 = 成功，0 = 引擎返回失败，-1 = SEH 异常。
inline int Process(FnProcess fn, void* eng, const float* in, float* out,
                   int frames) {
#if defined(_MSC_VER)
    __try {
        fn(eng, in, out, frames);
        return 1;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    fn(eng, in, out, frames);
    return 1;
#endif
}

// 返回值：1 = 成功，0 = 引擎返回失败，-1 = SEH 异常。
inline int GetActiveGeometry(FnGetActiveGeometry fn, void* eng,
                             auradsp_geometry* out) {
#if defined(_MSC_VER)
    __try {
        return fn(eng, out) == AURADSP_OK ? 1 : 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    return fn(eng, out) == AURADSP_OK ? 1 : 0;
#endif
}

// 返回值：1 = 成功，0 = 引擎返回失败，-1 = SEH 异常。
inline int GetActiveGeometry(FnGetActiveGeometryStatus fn, void* eng,
                             auradsp_geometry* out) {
#if defined(_MSC_VER)
    __try {
        return fn(eng, out) == AURADSP_OK ? 1 : 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    return fn(eng, out) == AURADSP_OK ? 1 : 0;
#endif
}

// 返回值：1 = 成功，0 = 引擎返回失败，-1 = SEH 异常。
inline int SetParam(FnSetParam fn, void* eng, const char* id, const void* data,
                    unsigned int bytes) {
#if defined(_MSC_VER)
    __try {
        return fn(eng, id, data, bytes) == 0 ? 1 : 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    return fn(eng, id, data, bytes) == 0 ? 1 : 0;
#endif
}

// 返回值：1 = 成功，0 = 引擎返回失败，-1 = SEH 异常。
inline int GetParam(FnGetParam fn, void* eng, const char* id, void* out,
                    unsigned int bytes) {
#if defined(_MSC_VER)
    __try {
        return fn(eng, id, out, bytes) == 0 ? 1 : 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    return fn(eng, id, out, bytes) == 0 ? 1 : 0;
#endif
}

// 返回值：>=0 = 读取帧数，-1 = SEH 异常。
inline int VizRead(FnVizRead fn, void* eng, void* out, int count) {
#if defined(_MSC_VER)
    __try {
        return fn(eng, out, count);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    return fn(eng, out, count);
#endif
}

// 返回值：>=0 = 读取帧数，-1 = SEH 异常。
inline int PcmRead(FnPcmRead fn, void* eng, float* out, unsigned int frames) {
#if defined(_MSC_VER)
    __try {
        return (int)fn(eng, out, frames);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    return (int)fn(eng, out, frames);
#endif
}

// 返回值：1 = 成功，-1 = SEH 异常。
inline int Destroy(FnDestroy fn, void* eng) {
#if defined(_MSC_VER)
    __try {
        fn(eng);
        return 1;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
#else
    fn(eng);
    return 1;
#endif
}

}  // namespace aura_seh
