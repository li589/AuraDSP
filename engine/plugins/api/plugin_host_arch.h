#pragma once
// 插件二进制架构与宿主架构的公共枚举/映射（PLG-57，2026-12-28）。
//
// 只依赖标准整数类型，不包含平台头：引擎、宿主、扫描器与测试都可直接包含。
// 二进制架构由 PE/ELF 头判定（platform/*/win32_util.*），宿主架构由编译目标
// 决定；两者分开命名，避免把「插件是 ARM64」与「宿主是 ARM64」混为一谈。

#include <cstdint>

namespace auradsp {

enum class PluginBinaryArch : uint8_t {
    Unknown = 0,
    X86,
    X64,
    Arm64,
};

enum class HostArch : uint8_t {
    X64 = 0,
    X86 = 1,
    Arm64 = 2,
};

inline HostArch hostNativeHostArch() {
#if defined(_M_ARM64) || defined(__aarch64__)
    return HostArch::Arm64;
#elif defined(_M_X64) || defined(__x86_64__)
    return HostArch::X64;
#elif defined(_M_IX86) || defined(__i386__)
    return HostArch::X86;
#else
    return HostArch::X64;
#endif
}

inline HostArch hostArchForPluginArch(PluginBinaryArch arch) {
    switch (arch) {
        case PluginBinaryArch::X86:   return HostArch::X86;
        case PluginBinaryArch::Arm64: return HostArch::Arm64;
        default:                      return HostArch::X64;
    }
}

inline PluginBinaryArch pluginArchForHostArch(HostArch arch) {
    switch (arch) {
        case HostArch::X86:   return PluginBinaryArch::X86;
        case HostArch::Arm64: return PluginBinaryArch::Arm64;
        default:              return PluginBinaryArch::X64;
    }
}

inline const char* hostClientArchName(HostArch arch) {
    switch (arch) {
        case HostArch::X64:   return "x64";
        case HostArch::X86:   return "x86";
        case HostArch::Arm64: return "arm64";
        default:              return "";
    }
}

// 槽位 remoteClientKind 的编码：0=local，1=x64，2=x86，3=arm64。
inline int hostArchClientKind(HostArch arch) {
    switch (arch) {
        case HostArch::X64:   return 1;
        case HostArch::X86:   return 2;
        case HostArch::Arm64: return 3;
        default:              return 0;
    }
}

} // namespace auradsp
