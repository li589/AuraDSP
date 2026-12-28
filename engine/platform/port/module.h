/* 平台端口：动态模块（插件二进制）加载（M2 插件平台归类，2026-10-29）。
 *
 * 控制线程专用：LoadLibrary/FreeLibrary 非 RT-safe，严禁进入 auradsp_process 调用图。
 * Windows 实现位于 plugins/platform/win32/plugin_module.cpp：UTF-8 → UTF-16 后
 * LoadLibraryExW(LOAD_WITH_ALTERED_SEARCH_PATH)，保持插件依赖 DLL 的搜索语义；
 * 其他平台实现后补。
 *
 * 句柄是不透明指针，仅可回传给 module_symbol / module_close。 */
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

void* module_open_utf8(const char* utf8_path);
void* module_symbol(void* module, const char* symbol_name);
void module_close(void* module);

/* 实例模块保命放弃（2026-12-10 Carla 卸载闪退定罪）：凡被格式实例类
 * 真正实例化过的插件模块，卸载时禁止 module_close，改走本函数登记泄漏：
 * 模块映像留驻进程直至退出，同路径再加载由 dlopen/LoadLibrary 引用计数
 * 复用同一映像。
 *
 * 定罪链（Kali Xvfb 真 App 复现 + LD_PRELOAD 禁 dlclose 对照）：VST2
 * 实例走完 activate→process→deactivate→DESTROY 后 dlclose Carla 模块，
 * 数秒内任一 Flutter 线程下一次 g_thread_self 即以 pthread_setspecific
 * EINVAL abort（DPF/JUCE 系插件在加载期注册的 TLS/GType 等进程级状态
 * 被模块析构链销毁，宿主 GLib 私有键随之失效）；禁掉 dlclose 后同一
 * 卸载流程干净通过。业界宿主对已实例化模块普遍只泄漏不卸载，同理。
 *
 * 适用面：仅格式实例类（当前仅 VST2——其无模块级 init/deinit 配对，
 * 泄漏无副作用；CLAP/VST3 的 deinit/ExitDll 后工厂毒化靠真卸载重装
 * 恢复，见 module_entry_session.h，其 module_close 维持不动）。
 * 元数据/扫描类短开模块从未激活，不走此路、维持 module_close。 */
void module_abandon(void* module);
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
