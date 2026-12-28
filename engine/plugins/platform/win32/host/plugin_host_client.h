#pragma once

#include "plugin_host_arch.h"
#include "plugin_ipc_protocol.h"
#include "plugin_shared_region.h"

#if defined(_WIN32)
#include <windows.h>
#else
#include <sys/types.h>
// POSIX 唤醒信号量类型（见 posix/host/plugin_host_client_posix.cpp
// 的 F-6 对应说明）。sem_t 在 glibc 是 typedef 而非 struct 标签，
// 无法前置声明，直接包含 <semaphore.h>。
#include <semaphore.h>
#endif

#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace auradsp {

/* 多架构宿主（PLG-57，2026-12-28）：远程客户端按目标架构分工——
 * X64 客户端驱动 plugin_host_x64[.exe]，X86 客户端驱动 32 位桥宿主
 * plugin_host_x86[.exe]，Arm64 客户端驱动原生 ARM64 宿主
 * plugin_host_arm64[.exe]。manager 按插件二进制架构分派（见
 * PluginHostManager::remoteClientFor）。HostArch 定义在公共头
 * plugin_host_arch.h，与 PluginBinaryArch 分开命名。 */
bool hostClientArchRunnable(HostArch arch);

class PluginHostClient {
public:
    explicit PluginHostClient(HostArch arch = HostArch::X64);
    ~PluginHostClient();

    HostArch arch() const { return m_arch; }

    PluginHostClient(const PluginHostClient&) = delete;
    PluginHostClient& operator=(const PluginHostClient&) = delete;

    /* Reads AURA_PLUGIN_HOST_MODE. Returns true when this client was launched.
     * allowScanHost（2026-11-04）：本机架构客户端在非 process 模式下也允许启动——
     * 仅用于「深扫借宿主做」的隔离，不改变加载语义（processMode() 仍如实返回，
     * 管理器只在它为真时才把加载转成远程）。跨架构宿主（x86 位桥、ARM64 上的
     * x64 模拟宿主等）不受此参数影响，只要可运行且 exe 在位即恒为远程。 */
    bool start(bool allowScanHost = false);
    void shutdown();

    bool processMode() const { return m_processMode.load(std::memory_order_acquire); }
    bool alive() const;
    bool ensureHost();

    std::shared_ptr<SharedRegion> region() const;
    uint32_t hostPid() const { return m_hostPid.load(std::memory_order_acquire); }
    uint64_t generation() const { return m_generation.load(std::memory_order_acquire); }

    /* F-6: 宿主音频线程的唤醒信号（自动重置事件，命名 <shmName>.wake）。
     * 借用句柄：ProcessPluginProxy 在 load()（控制路径）缓存后由音频线程
     * 唤醒宿主（Win32 SetEvent / POSIX sem_post），缓存方不得关闭。
     * 宿主重启后旧句柄指向上一代信号（无害丢失），宿主等待自带 2 ms
     * 超时兜底，下次 load 重新缓存。
     * 调用约定：仅在 load() 成功后的控制路径读取（此时无并发写者）。
     * POSIX 侧类型为 sem_t*（命名信号量），语义对应见平台实现。 */
#if defined(_WIN32)
    HANDLE wakeEvent() const { return m_wakeEvent; }
#else
    sem_t* wakeEvent() const { return m_wakeEvent; }
#endif

    bool load(uint32_t slot, const std::string& path, const std::string& pluginId,
              double sampleRate, uint32_t maxBlockSize,
              ipc::RemotePluginInfo& outInfo, std::string& outError,
              const platform::ModuleTrustedIdentity* trusted = nullptr);
    /* 深扫元数据查询（v5，2026-11-04）：宿主内 driver->queryMetadata 直出，
     * 一次可返回多条（VST3 一包多插件）。timeoutMs 与进程内深扫的 3000ms 同口径；
     * 超时/失败返回 false 且 out 保持为空，调用方按各自策略回退。
     *
     * timedOut（2026-12-10）：非空时回填「这次失败是否属于请求超时（宿主仍存活）
     * 而非宿主崩溃」。区分依据见 requestLocked——超时杀进程前先探测存活：
     * 仍 WAIT_TIMEOUT = 超时（宿主被本端主动杀），否则 = 崩溃。预检据此把超时
     * 报成 probe-timeout（不入崩溃隔离名单），崩溃才报 host-crashed。 */
    bool queryMetadata(const std::string& path,
                       std::vector<ipc::RemotePluginInfo>& out,
                       int timeoutMs = 3000,
                       bool* timedOut = nullptr,
                       const platform::ModuleTrustedIdentity* trusted = nullptr);
    bool unload(uint32_t slot);
    bool setBypass(uint32_t slot, bool bypass);
    bool getBypass(uint32_t slot, bool& bypass);
    uint32_t getLatency(uint32_t slot);
    /* PLUG-ISO-1：把 close 名单送进宿主进程落其实自身全局（特殊卸载
     * 在隔离进程内同口径生效）。宿主过旧（不认识 op）时返回 false。 */
    bool setEditorQuarantine(const std::string& patternsCsv);
    bool showEditor(uint32_t slot, const std::string& title);
    bool closeEditor(uint32_t slot);
    bool isEditorOpen(uint32_t slot);
    bool savePreset(uint32_t slot, const std::string& path);
    bool loadPreset(uint32_t slot, const std::string& path);
    bool setStage(uint32_t slot, int stage);
    int getStage(uint32_t slot);
    bool updateFormat(double sampleRate, uint32_t maxBlockSize);
    bool setChannelHint(uint32_t channels);

    int scanPlugins(const std::string& extraDirsJson, bool deepScan);
    int scanBegin(const std::string& extraDirsJson, bool deepScan);
    int scanStep(int maxItems);
    int scanEnd();
    int scanProcessed();
    int scanTotal();
    int getScannedCount();
    std::string getScannedItemJson(uint32_t index);
    std::string getAllScannedJson();

private:
    bool launchLocked();
    bool ensureHostLocked();
    void closeHostHandlesLocked();
    bool connectPipeLocked();
    /* timeoutMs：等宿主回复的上界（2026-10-28）。深扫单项可能让宿主卡在
     * LoadLibrary/实例化（无响应），旧实现阻塞 ReadFile 永久等待，UI 永远
     * 停在「正在扫描」。超时 = 认为宿主失联：杀进程 + 标记管道失效，下次
     * 调用 ensureHostLocked 会重启一个干净宿主。 */
    bool requestLocked(ipc::Op op, const std::vector<uint8_t>& payload,
                       std::string* outPayload, int32_t* outStatus,
                       int timeoutMs = 60000, bool* timedOut = nullptr);
    bool request(ipc::Op op, const std::vector<uint8_t>& payload,
                 std::string* outPayload, int32_t* outStatus,
                 int timeoutMs = 60000, bool* timedOut = nullptr);
    bool simple(ipc::Op op, const std::vector<uint8_t>& payload,
                int32_t* outStatus, int timeoutMs = 60000);

    const HostArch m_arch;
    std::atomic<bool> m_processMode{false};
    std::atomic<uint32_t> m_hostPid{0};
    std::atomic<uint64_t> m_generation{0};

    mutable std::mutex m_mutex;
    // alive() is called from the audio thread (proxy priming) and
    // must never block on m_mutex, which control paths hold for
    // entire pipe round trips. alive() try-locks and falls back to
    // this last-known value when the mutex is contended.
    mutable std::atomic<bool> m_aliveCache{false};
    std::shared_ptr<SharedRegion> m_region;
#if defined(_WIN32)
    HANDLE m_pipe = nullptr;
    HANDLE m_process = nullptr;
    HANDLE m_job = nullptr;
    // F-6: 宿主音频线程唤醒事件。m_mutex 保护写（launchLocked /
    // closeHostHandlesLocked），控制路径经 wakeEvent() 读。
    HANDLE m_wakeEvent = nullptr;
    std::wstring m_pipeName;
    std::wstring m_shmName;
#else
    int m_pipe = -1;             // Unix domain socket fd
    pid_t m_process = 0;         // 宿主进程 pid（0 = 无）
    // F-6: 宿主音频线程唤醒信号量（命名 POSIX 信号量）。m_mutex
    // 保护写（launchLocked / closeHostHandlesLocked）。
    sem_t* m_wakeEvent = nullptr;
    std::string m_pipeName;      // socket 文件系统路径
    std::string m_socketDir;     // 本次启动的 0700 私有 socket 目录
    std::string m_shmName;       // shm_open 名称（/ 开头）
#endif
    bool m_pipeHealthy = false;
    uint32_t m_requestId = 1;
};

} // namespace auradsp
