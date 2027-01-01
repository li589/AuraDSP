/* 平台端口：动态模块（插件二进制）加载（M2 插件平台归类，2026-10-29）。
 *
 * 控制线程专用：LoadLibrary/FreeLibrary 非 RT-safe，严禁进入 auradsp_process 调用图。
 * Windows 实现位于 plugins/platform/win32/plugin_module.cpp：UTF-8 → UTF-16 后
 * LoadLibraryExW(LOAD_WITH_ALTERED_SEARCH_PATH)，保持插件依赖 DLL 的搜索语义；
 * 其他平台实现后补。
 *
 * 每次加载返回独立 ModuleLoadToken（按次加载 token/所有权 API，PLG-60），
 * 仅可回传给 module_symbol / module_release；不再暴露裸句柄 close。 */
#pragma once

#include <cstdint>
#include <string>

namespace auradsp {
namespace platform {

/* A-10（2026-12-28）：可信插件身份。由 Dart 信任判定产出，经 C ABI / 宿主 IPC
 * 传到真正调用 module_open_utf8 的线程；存在时加载器必须按句柄锁定并复核身份，
 * 关闭「信任复核 → native load」之间的 TOCTOU 窗口。
 *
 * resolvedPath：解析后的真实路径（文件或 .vst3 bundle 目录）。
 * binaryPath：实际要加载的二进制路径；文件型等于 resolvedPath，目录型为
 *             Contents/<arch>/<name>.vst3（或 .so）。
 * 目录型同时校验目录句柄与内层二进制句柄；文件型校验文件句柄。
 * Windows 比较 size/LastWrite/Creation；POSIX 比较 st_size/st_mtim/st_ctim/st_mode。 */
struct ModuleTrustedIdentity {
    std::string resolvedPath;
    std::string binaryPath;
    bool isDirectory = false;
    uint64_t size = 0;
    uint64_t modifiedUs = 0;
    uint64_t changedUs = 0;
    uint32_t mode = 0;
    bool hasBinary = false;
    uint64_t binarySize = 0;
    uint64_t binaryModifiedUs = 0;
    uint64_t binaryChangedUs = 0;
    uint32_t binaryMode = 0;
};

/* 线程局部可信加载上下文：仅控制线程在加载/探测调用期间设置。 */
const ModuleTrustedIdentity* module_thread_trust();
void module_set_thread_trust(const ModuleTrustedIdentity* identity);

class ScopedModuleTrust {
public:
    explicit ScopedModuleTrust(const ModuleTrustedIdentity* identity)
        : previous_(module_thread_trust()) {
        module_set_thread_trust(identity);
    }
    ~ScopedModuleTrust() { module_set_thread_trust(previous_); }
    ScopedModuleTrust(const ScopedModuleTrust&) = delete;
    ScopedModuleTrust& operator=(const ScopedModuleTrust&) = delete;

private:
    const ModuleTrustedIdentity* previous_;
};

/* 按次加载 token/所有权 API（PLG-60，2026-12-28）。
 *
 * 背景（2026-12-10 Carla 卸载闪退定罪）：凡被格式实例类真正实例化过的
 * VST2 模块，卸载时禁止真卸载（dlclose/FreeLibrary），否则 DPF/JUCE 系
 * 插件在加载期注册的 TLS/GType 等进程级状态被模块析构链销毁，宿主随后
 * 在任意线程 abort。旧 API 的 module_abandon 只是登记、module_close 不查
 * 登记表，铁律全靠调用方纪律；且不能简单让 module_close 查全局名单——
 * 同一映像被元数据扫描再次 LoadLibrary/dlopen 时引用计数 +1，那次扫描
 * 结束必须照常 close 还回自己这一份，否则每次扫描都会多留一份引用。
 *
 * 新模型：每次 module_open_utf8 成功返回一个独立的 ModuleLoadToken，拥有
 * 该次加载的一份引用计数；token 不可拷贝、只能移动，析构不自动释放。
 * 释放必须走 module_release(token)，由 port 层按 token 的释放策略强制：
 *   - Close（默认）：真正卸载，适用于 CLAP/VST3 实例与从未实例化的扫描；
 *   - Abandon：只登记泄漏、绝不卸载，适用于已实例化的 VST2 模块。
 * 同一映像多次加载得到不同 token，各自释放自己的引用计数，互不干扰。
 * 不再公开裸句柄的 module_close/module_abandon，调用方无法绕过 token。 */
enum class ModuleReleaseMode : uint8_t {
    Close = 0,
    Abandon = 1,
};

enum class ModuleReleaseOutcome : uint8_t {
    Invalid = 0,
    Closed = 1,
    Abandoned = 2,
};

struct ModuleLoadToken {
    void* handle = nullptr;
    ModuleReleaseMode releaseMode = ModuleReleaseMode::Close;
    bool released = false;

    ModuleLoadToken() = default;
    ModuleLoadToken(const ModuleLoadToken&) = delete;
    ModuleLoadToken& operator=(const ModuleLoadToken&) = delete;
    ModuleLoadToken(ModuleLoadToken&& other) noexcept
        : handle(other.handle),
          releaseMode(other.releaseMode),
          released(other.released) {
        other.handle = nullptr;
        other.released = true;
    }
    ModuleLoadToken& operator=(ModuleLoadToken&& other) noexcept {
        if (this != &other) {
            handle = other.handle;
            releaseMode = other.releaseMode;
            released = other.released;
            other.handle = nullptr;
            other.released = true;
        }
        return *this;
    }
    explicit operator bool() const { return handle != nullptr && !released; }
};

ModuleLoadToken module_open_utf8(const char* utf8_path);
void* module_symbol(ModuleLoadToken& token, const char* symbol_name);
/* 标记 token 释放时只登记泄漏、绝不卸载；只能从 Close 升级到 Abandon，
 * 不可降级；对无效/已释放 token 无操作。 */
void module_mark_abandoned(ModuleLoadToken& token);
/* 按 token 的释放策略释放本次加载：Close 真正卸载，Abandon 登记泄漏；
 * 无效/已释放返回 Invalid（幂等）。释放后 token 清空。 */
ModuleReleaseOutcome module_release(ModuleLoadToken& token);

inline void* module_handle(const ModuleLoadToken& token) {
    return token.released ? nullptr : token.handle;
}
inline bool module_token_valid(const ModuleLoadToken& token) {
    return token.handle != nullptr && !token.released;
}
inline bool module_is_abandoned(const ModuleLoadToken& token) {
    return token.releaseMode == ModuleReleaseMode::Abandon;
}

unsigned long module_last_error();

/* 最近一次失败的可读文本（含平台错误码/系统文案）。
 * Windows：GetLastError + FormatMessage（失败时退化为 "Win32 error N"）。
 * Linux/Android：dlerror() 捕获串（读取即清除，实现需在失败点就地快照）。
 * 线程契约：返回线程局部缓冲，仅控制线程可用；无错误时返回空串（非 null）。
 * CP-11（2026-11-01）：与 module_last_error 并存——数值用于机器判断，
 * 文本用于诊断展示，避免 Linux 的 dlerror 文本被迫塞进 unsigned long。 */
const char* module_last_error_text();

} // namespace platform
} // namespace auradsp
