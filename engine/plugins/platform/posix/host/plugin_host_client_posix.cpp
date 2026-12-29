// plugin_host_client_posix.cpp —— PluginHostClient 的 POSIX 实现。
//
// 与 platform/win32/host/plugin_host_client.cpp 同类同接口同协议，
// 平台接缝按 POSIX 重表达：
//   - 控制通道：命名管道 → Unix domain socket（在 XDG_RUNTIME_DIR
//     或 /tmp 下建 0700 私有目录，socket 名含引擎 pid + 代际 serial）；
//   - 进程管理：CreateProcess/JobObject → fork+exec；宿主侧以
//     PR_SET_PDEATHSIG + getppid 轮询双保险防僵尸（见宿主 main）；
//     引擎侧终止走 SIGTERM → SIGKILL 并 waitpid 回收；
//   - 宿主定位：GetModuleFileName(engine.dll) → dladdr(本库符号)
//     取 libauradsp_engine.so 所在目录，同目录找 plugin_host_x64
//     （双宿主架构命名，Linux 无扩展名）；
//   - F-6 唤醒：命名事件 → 命名 POSIX 信号量（shm 名 + ".wake"），
//     宿主创建、客户端在 Hello 后打开，sem_post 唤醒（与 SetEvent
//     同为无分配无锁的内核调用，RT-safe 口径一致）；
//   - 读超时：PeekNamedPipe 轮询 → poll() + waitpid 存活检查，
//     超时杀宿主的隔离语义与 Win32 版一致。
#include "plugin_host_client.h"

#include "win32_util.h"

#include <cerrno>
#include <chrono>
#include <csignal>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <string>
#include <thread>
#include <vector>

#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <semaphore.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

namespace auradsp {
namespace {

std::atomic<uint32_t> s_hostCounter{1};

bool writeAll(int fd, const void* data, size_t size) {
    const auto* p = static_cast<const uint8_t*>(data);
    while (size > 0) {
        const ssize_t n = ::send(fd, p, size, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        p += n;
        size -= static_cast<size_t>(n);
    }
    return true;
}

bool readAll(int fd, void* data, size_t size) {
    auto* p = static_cast<uint8_t*>(data);
    while (size > 0) {
        const ssize_t n = ::recv(fd, p, size, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        p += n;
        size -= static_cast<size_t>(n);
    }
    return true;
}

bool hostExited(pid_t pid) {
    if (pid <= 0) return true;
    int status = 0;
    return ::waitpid(pid, &status, WNOHANG) != 0;
}

/* 带超时的读：poll 等可读，期间轮询宿主存活（语义同 Win32 版
 * readAllTimeout：宿主死了立即失败，不空等到超时）。 */
// PLG-20: three-state read result; timedOut is only for a genuine
// deadline expiry with the host still alive, never inferred from
// kill(pid,0) (true for zombies) after a broken pipe.
enum class ReadResult { Ok, Timeout, Broken };
ReadResult readAllTimeout(int fd, void* data, size_t size, pid_t proc,
                    int timeoutMs) {
    auto* p = static_cast<uint8_t*>(data);
    const auto deadline =
        std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs);
    while (size > 0) {
        const auto now = std::chrono::steady_clock::now();
        if (now >= deadline) return ReadResult::Timeout;
        const int remain = static_cast<int>(
            std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now)
                .count());
        pollfd pfd{};
        pfd.fd = fd;
        pfd.events = POLLIN;
        const int slice = remain < 50 ? remain : 50;
        const int r = ::poll(&pfd, 1, slice);
        if (r < 0) {
            if (errno == EINTR) continue;
            return ReadResult::Broken;
        }
        if (r > 0 && (pfd.revents & (POLLIN | POLLHUP | POLLERR))) {
            const ssize_t n = ::recv(fd, p, size, 0);
            if (n < 0) {
                if (errno == EINTR) continue;
                return ReadResult::Broken;
            }
            if (n == 0) return ReadResult::Broken;
            p += n;
            size -= static_cast<size_t>(n);
            continue;
        }
        if (proc > 0 && hostExited(proc)) return ReadResult::Broken;
    }
    return ReadResult::Ok;
}

/* 超时/失联的宿主不可复用：杀进程并让下次 ensureHostLocked 重启。 */
void killHostOnTimeout(pid_t& proc) {
    if (proc <= 0) return;
    ::kill(proc, SIGKILL);
    int status = 0;
    ::waitpid(proc, &status, 0);
    proc = 0;
}

std::string moduleDirectory() {
    Dl_info info{};
    if (!dladdr(reinterpret_cast<void*>(&moduleDirectory), &info) ||
        !info.dli_fname) {
        return {};
    }
    std::string path = info.dli_fname;
    const size_t slash = path.find_last_of('/');
    if (slash == std::string::npos) return {};
    return path.substr(0, slash);
}

std::string hostExecutablePath(HostArch arch) {
    const std::string dir = moduleDirectory();
    if (dir.empty()) return {};
    const std::string exeName = (arch == HostArch::X86)
        ? "plugin_host_x86"
        : (arch == HostArch::Arm64 ? "plugin_host_arm64"
                                   : "plugin_host_x64");
    // PLG-15：不再尝试父目录 `../` 候选，避免执行产品树外的同名 exe。
    const std::string candidates[] = {
        dir + "/" + exeName,
        dir + "/bin/" + exeName,
        dir + "/lib/" + exeName
    };
    for (const auto& path : candidates) {
        if (::access(path.c_str(), X_OK) == 0) return path;
    }
    return dir + "/" + exeName;
}

static std::string unusedLegacyHostPath(HostArch arch) {
    const std::string dir = moduleDirectory();
    // 多架构宿主命名（PLG-57）：Linux 宿主为无扩展名 ELF，按架构分名。
    if (arch == HostArch::X86) return dir + "/plugin_host_x86";
    if (arch == HostArch::Arm64) return dir + "/plugin_host_arm64";
    return dir + "/plugin_host_x64";
}

std::string socketBaseDir() {
    if (const char* xdg = std::getenv("XDG_RUNTIME_DIR");
        xdg && xdg[0] == '/') {
        // 存在性校验（审查修复 2026-11-03）：env 指向已不存在的
        // 目录时（陈旧会话变量/临时目录被清），宿主 bind 必然失败，
        // 而远程模式下扫描/加载只会静默归零、无任何回落——实测
        // 踩到过。目录不在或不可写即回退 /tmp（恒存在）。
        struct stat st {};
        if (::stat(xdg, &st) == 0 && S_ISDIR(st.st_mode) &&
            ::access(xdg, W_OK) == 0) {
            return xdg;
        }
    }
    return "/tmp";
}

std::string createSocketDir() {
    std::string base = socketBaseDir();
    sockaddr_un probe{};
    if (base.size() + 48 >= sizeof(probe.sun_path)) base = "/tmp";
    std::string tmpl = base + "/auradsp-plugin-host-XXXXXX";
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    char* dir = ::mkdtemp(buf.data());
    if (!dir) return {};
    if (::chmod(dir, 0700) != 0) {
        ::rmdir(dir);
        return {};
    }
    return dir;
}

} // namespace

bool hostClientArchRunnable(HostArch arch) {
    return hostArchRunnable(pluginArchForHostArch(arch));
}

PluginHostClient::PluginHostClient(HostArch arch) : m_arch(arch) {}

PluginHostClient::~PluginHostClient() {
    shutdown();
}

bool PluginHostClient::start(bool allowScanHost) {
    if (!hostClientArchRunnable(m_arch)) return false;
    const char* mode = std::getenv("AURA_PLUGIN_HOST_MODE");
    const HostArch native = hostNativeHostArch();
    bool processMode = false;
    if (m_arch == native) {
        processMode = (mode && strcasecmp(mode, "process") == 0);
        /* allowScanHost（2026-11-04）：非 process 模式下也允许拉起本机架构宿主，
         * 但那只是深扫借宿主做隔离——processMode() 仍为 false，加载保持进程内。 */
        if (!processMode && !allowScanHost) return false;
    } else {
        // 跨架构宿主是必需机制，只要二进制在位且 OS 可运行即自适应启用；
        // 仅当显式禁用时才关闭。
        if (mode && (strcasecmp(mode, "disabled") == 0 || strcasecmp(mode, "off") == 0 || strcasecmp(mode, "none") == 0)) {
            return false;
        }
        processMode = true;
    }
    const std::string exe = hostExecutablePath(m_arch);
    // 须存在「且可执行」：产物经压缩包/工件流转可能丢失 +x，
    // 此时若仍宣称远程可用，后续每次 spawn 都会 EACCES 失败、
    // 扫描静默归零（CI 工件往返实测，2026-11-02）。不可执行
    // 即按宿主缺失处理，manager 回落进程内，与 Windows 的
    // 「exe 不在位则进程内」口径一致。
    if (exe.empty() || ::access(exe.c_str(), X_OK) != 0) return false;
    m_processMode.store(processMode, std::memory_order_release);
    return true;
}

bool PluginHostClient::alive() const {
    std::unique_lock<std::mutex> lock(m_mutex, std::try_to_lock);
    if (!lock.owns_lock()) {
        return m_aliveCache.load(std::memory_order_acquire);
    }
    int status = 0;
    const bool ok = m_pipeHealthy && m_pipe >= 0 && m_process > 0 &&
                    m_region && ::waitpid(m_process, &status, WNOHANG) == 0;
    m_aliveCache.store(ok, std::memory_order_release);
    return ok;
}

bool PluginHostClient::ensureHost() {
    std::lock_guard<std::mutex> lock(m_mutex);
    return ensureHostLocked();
}

bool PluginHostClient::ensureHostLocked() {
    if (m_pipeHealthy && m_pipe >= 0 && m_process > 0 && m_region) {
        int status = 0;
        if (::waitpid(m_process, &status, WNOHANG) == 0) return true;
    }
    return launchLocked();
}

std::shared_ptr<SharedRegion> PluginHostClient::region() const {
    std::lock_guard<std::mutex> lock(m_mutex);
    return m_region;
}

void PluginHostClient::shutdown() {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (m_pipe >= 0 && m_pipeHealthy) {
        std::string ignored;
        int32_t status = 0;
        requestLocked(ipc::Op::Shutdown, {}, &ignored, &status);
    }
    closeHostHandlesLocked();
    m_region.reset();
    m_pipeHealthy = false;
}

void PluginHostClient::closeHostHandlesLocked() {
    if (m_wakeEvent) {
        sem_close(m_wakeEvent);
        m_wakeEvent = nullptr;
    }
    if (m_pipe >= 0) {
        ::close(m_pipe);
        m_pipe = -1;
    }
    if (!m_pipeName.empty()) {
        ::unlink(m_pipeName.c_str());
        m_pipeName.clear();
    }
    if (!m_socketDir.empty()) {
        ::rmdir(m_socketDir.c_str());
        m_socketDir.clear();
    }
    if (m_process > 0) {
        int status = 0;
        if (::waitpid(m_process, &status, WNOHANG) == 0) {
            ::kill(m_process, SIGTERM);
            const auto deadline = std::chrono::steady_clock::now() +
                                  std::chrono::milliseconds(1500);
            bool reaped = false;
            while (std::chrono::steady_clock::now() < deadline) {
                if (::waitpid(m_process, &status, WNOHANG) != 0) {
                    reaped = true;
                    break;
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(5));
            }
            if (!reaped) {
                ::kill(m_process, SIGKILL);
                ::waitpid(m_process, &status, 0);
            }
        }
        m_process = 0;
    }
    m_hostPid.store(0, std::memory_order_release);
    m_pipeHealthy = false;
}

bool PluginHostClient::launchLocked() {
    closeHostHandlesLocked();
    m_region.reset();

    const std::string exe = hostExecutablePath(m_arch);
    // 须存在「且可执行」：产物经压缩包/工件流转可能丢失 +x，
    // 此时若仍宣称远程可用，后续每次 spawn 都会 EACCES 失败、
    // 扫描静默归零（CI 工件往返实测，2026-11-02）。不可执行
    // 即按宿主缺失处理，manager 回落进程内，与 Windows 的
    // 「exe 不在位则进程内」口径一致。
    if (exe.empty() || ::access(exe.c_str(), X_OK) != 0) return false;

    const uint32_t serial = s_hostCounter.fetch_add(1, std::memory_order_relaxed);
    const uint32_t pid = static_cast<uint32_t>(::getpid());
    m_shmName = "/AuraDSP.PluginHost." + std::to_string(pid) + "." +
                std::to_string(serial);

    m_region = SharedRegion::create(m_shmName);
    if (!m_region) return false;

    m_socketDir = createSocketDir();
    if (m_socketDir.empty()) {
        m_region.reset();
        return false;
    }
    m_pipeName = m_socketDir + "/host.sock";

    const std::string pipeArg = "--pipe=" + m_pipeName;
    const std::string shmArg = "--shm=" + m_shmName;
    const std::string parentArg = "--parent=" + std::to_string(pid);

    const pid_t child = ::fork();
    if (child < 0) {
        closeHostHandlesLocked();
        m_region.reset();
        return false;
    }
    if (child == 0) {
        // 子进程：降低优先级（对应 Win32 BELOW_NORMAL，防插件内部
        // 分析线程与 RT 音频抢 CPU），然后 exec 宿主。宿主侧另有
        // PR_SET_PDEATHSIG 兜底（父进程死亡即自裁）。
        (void)nice(5);
        ::execl(exe.c_str(), exe.c_str(), pipeArg.c_str(), shmArg.c_str(),
                parentArg.c_str(), static_cast<char*>(nullptr));
        _exit(127);
    }

    m_process = child;
    m_hostPid.store(static_cast<uint32_t>(child), std::memory_order_release);

    if (!connectPipeLocked()) {
        closeHostHandlesLocked();
        m_region.reset();
        return false;
    }

    std::string hello;
    int32_t status = 0;
    if (!requestLocked(ipc::Op::Hello, {}, &hello, &status) || status != 1) {
        closeHostHandlesLocked();
        m_region.reset();
        return false;
    }
    // PLG-14：确认共享头里的宿主 pid 就是本次拉起的子进程。
    if (m_region->header()->hostPid.load(std::memory_order_acquire) !=
        static_cast<uint32_t>(child)) {
        closeHostHandlesLocked();
        m_region.reset();
        return false;
    }

    /* F-6: 打开宿主音频线程的唤醒信号量。宿主在 accept 后、Ready
     * 前创建它，Hello 往返返回时必然已存在。打开失败不致命：宿主
     * 等待有 2 ms 超时兜底，代理侧缓存为空后干脆不 post。 */
    m_wakeEvent = sem_open((m_shmName + ".wake").c_str(), 0);
    if (m_wakeEvent == SEM_FAILED) m_wakeEvent = nullptr;

    m_generation.fetch_add(1, std::memory_order_acq_rel);
    m_pipeHealthy = true;
    return true;
}

bool PluginHostClient::connectPipeLocked() {
    const auto deadline =
        std::chrono::steady_clock::now() + std::chrono::seconds(10);
    while (std::chrono::steady_clock::now() < deadline) {
        const int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
        if (fd < 0) return false;
        sockaddr_un addr{};
        addr.sun_family = AF_UNIX;
        std::strncpy(addr.sun_path, m_pipeName.c_str(),
                     sizeof(addr.sun_path) - 1);
        if (::connect(fd, reinterpret_cast<sockaddr*>(&addr),
                      sizeof(addr)) == 0) {
            // 对端凭据校验（安全审查 2026-11-02）：路径回退 /tmp
            // 时要防同机其他用户抢先在可预测路径上 bind 假宿主、
            // 向引擎回灌伪造的 IPC 应答。uid 不符即判定路径已被
            // 占用/劫持，立即失败（不重试同一路径），上层回落
            // 进程内——与宿主侧 SO_PEERCRED 校验成对。
            ucred cred{};
            socklen_t credLen = sizeof(cred);
            if (::getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred,
                             &credLen) != 0 ||
                cred.uid != ::getuid() ||
                cred.pid != m_process) {
                ::close(fd);
                return false;
            }
            m_pipe = fd;
            return true;
        }
        ::close(fd);
        if (m_process > 0 && hostExited(m_process)) return false;
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
    return false;
}

bool PluginHostClient::requestLocked(ipc::Op op, const std::vector<uint8_t>& payload,
                                     std::string* outPayload, int32_t* outStatus,
                                     int timeoutMs, bool* timedOut) {
    if (timedOut) *timedOut = false;
    if (m_pipe < 0 || !m_region) return false;
    if (payload.size() > ipc::kMaxControlPayload) return false;

    ipc::MsgHeader header = {};
    header.magic = ipc::kMagic;
    header.version = static_cast<uint16_t>(ipc::kProtocolVersion);
    header.op = static_cast<uint16_t>(op);
    header.payloadSize = static_cast<uint32_t>(payload.size());
    header.requestId = m_requestId++;

    if (!writeAll(m_pipe, &header, sizeof(header)) ||
        (!payload.empty() && !writeAll(m_pipe, payload.data(), payload.size()))) {
        m_pipeHealthy = false;
        return false;
    }

    ipc::MsgResponse response = {};
    const ReadResult hdrResult =
        readAllTimeout(m_pipe, &response, sizeof(response), m_process, timeoutMs);
    if (hdrResult != ReadResult::Ok) {
        // 超时或宿主死亡：杀进程（幂等）+ 标记管道失效。下次请求自动重启。
        //
        // 2026-12-10：杀进程**前**先探测存活（kill(pid,0)==0 表示进程仍在）——仍存活
        // 说明只是这条请求超时（插件卡在 LoadLibrary/实例化），记 timedOut=true 供预检
        // 报 probe-timeout 而非 host-crashed，避免一次超时被误当崩溃拉进隔离名单。
        if (timedOut) *timedOut = (hdrResult == ReadResult::Timeout);
        killHostOnTimeout(m_process);
        m_pipeHealthy = false;
        return false;
    }
    if (response.magic != ipc::kMagic ||
        response.version != static_cast<uint16_t>(ipc::kProtocolVersion) ||
        response.payloadSize > ipc::kMaxControlPayload) {
        m_pipeHealthy = false;
        return false;
    }

    std::string body;
    if (response.payloadSize > 0) {
        body.resize(response.payloadSize);
        const ReadResult bodyResult = readAllTimeout(
            m_pipe, body.data(), body.size(), m_process, timeoutMs);
        if (bodyResult != ReadResult::Ok) {
            if (timedOut) *timedOut = (bodyResult == ReadResult::Timeout);
            m_pipeHealthy = false;
            return false;
        }
    }

    if (outStatus) *outStatus = response.status;
    if (outPayload) *outPayload = std::move(body);
    return true;
}

bool PluginHostClient::request(ipc::Op op, const std::vector<uint8_t>& payload,
                               std::string* outPayload, int32_t* outStatus,
                               int timeoutMs, bool* timedOut) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!ensureHostLocked()) return false;
    if (!requestLocked(op, payload, outPayload, outStatus, timeoutMs, timedOut)) {
        closeHostHandlesLocked();
        return false;
    }
    return true;
}

bool PluginHostClient::simple(ipc::Op op, const std::vector<uint8_t>& payload,
                              int32_t* outStatus, int timeoutMs) {
    return request(op, payload, nullptr, outStatus, timeoutMs);
}

bool PluginHostClient::load(uint32_t slot, const std::string& path,
                            const std::string& pluginId, double sampleRate,
                            uint32_t maxBlockSize, ipc::RemotePluginInfo& outInfo,
                            std::string& outError,
                            const platform::ModuleTrustedIdentity* trusted) {
    ipc::Writer w;
    w.u32(slot);
    w.f64(sampleRate);
    w.u32(maxBlockSize);
    w.str(path);
    w.str(pluginId);
    const ipc::Op op = trusted ? ipc::Op::LoadTrusted : ipc::Op::Load;
    if (trusted) ipc::writeTrustedIdentity(w, *trusted);

    std::string body;
    int32_t status = 0;
    if (!request(op, w.data(), &body, &status) || status != 1) {
        outError = "plugin host load failed";
        return false;
    }
    if (body.size() != sizeof(ipc::RemotePluginInfo)) {
        outError = "plugin host returned malformed metadata";
        return false;
    }
    std::memcpy(&outInfo, body.data(), sizeof(outInfo));
    /* [审查 M8 2026-11-24] 九字符串字段全补 NUL 终止，与 Win32 侧
     * plugin_host_client.cpp load() 同口径：此前 POSIX 只补 3 个，
     * 畸形/旧版宿主把字段填满时引擎侧按 C 串读会越字段。 */
    outInfo.path[sizeof(outInfo.path) - 1] = '\0';
    outInfo.id[sizeof(outInfo.id) - 1] = '\0';
    outInfo.name[sizeof(outInfo.name) - 1] = '\0';
    outInfo.bundleName[sizeof(outInfo.bundleName) - 1] = '\0';
    outInfo.vendor[sizeof(outInfo.vendor) - 1] = '\0';
    outInfo.version[sizeof(outInfo.version) - 1] = '\0';
    outInfo.category[sizeof(outInfo.category) - 1] = '\0';
    outInfo.description[sizeof(outInfo.description) - 1] = '\0';
    outInfo.errorMessage[sizeof(outInfo.errorMessage) - 1] = '\0';
    outError = outInfo.errorMessage;
    return true;
}

bool PluginHostClient::queryMetadata(const std::string& path,
                                     std::vector<ipc::RemotePluginInfo>& out,
                                     int timeoutMs, bool* timedOut,
                                     const platform::ModuleTrustedIdentity* trusted) {
    out.clear();
    if (timedOut) *timedOut = false;
    if (path.empty()) return false;
    ipc::Writer w;
    w.str(path);
    const ipc::Op op = trusted ? ipc::Op::QueryMetadataTrusted : ipc::Op::QueryMetadata;
    if (trusted) ipc::writeTrustedIdentity(w, *trusted);

    std::string body;
    int32_t status = 0;
    if (!request(op, w.data(), &body, &status, timeoutMs,
                 timedOut) || status != 1) {
        return false;
    }
    /* v5 响应：u32 count + count × RemotePluginInfo；畸形一律当失败，不猜不截断。 */
    if (body.size() < sizeof(uint32_t)) return false;
    uint32_t count = 0;
    std::memcpy(&count, body.data(), sizeof(count));
    if (count == 0 || count > ipc::kMaxMetadataBatch) return false;
    const size_t need = sizeof(uint32_t) + static_cast<size_t>(count) * sizeof(ipc::RemotePluginInfo);
    if (body.size() < need) return false;

    out.resize(count);
    std::memcpy(out.data(), body.data() + sizeof(uint32_t),
                static_cast<size_t>(count) * sizeof(ipc::RemotePluginInfo));
    for (auto& info : out) {
        info.path[sizeof(info.path) - 1] = '\0';
        info.id[sizeof(info.id) - 1] = '\0';
        info.name[sizeof(info.name) - 1] = '\0';
        info.bundleName[sizeof(info.bundleName) - 1] = '\0';
        info.vendor[sizeof(info.vendor) - 1] = '\0';
        info.version[sizeof(info.version) - 1] = '\0';
        info.category[sizeof(info.category) - 1] = '\0';
        info.description[sizeof(info.description) - 1] = '\0';
        info.errorMessage[sizeof(info.errorMessage) - 1] = '\0';
    }
    return true;
}

bool PluginHostClient::unload(uint32_t slot) {
    ipc::Writer w;
    w.u32(slot);
    int32_t status = 0;
    return simple(ipc::Op::Unload, w.data(), &status) && status == 1;
}

bool PluginHostClient::setBypass(uint32_t slot, bool bypass) {
    ipc::Writer w;
    w.u32(slot);
    w.u8(bypass ? 1 : 0);
    int32_t status = 0;
    return simple(ipc::Op::SetBypass, w.data(), &status) && status == 1;
}

bool PluginHostClient::getBypass(uint32_t slot, bool& bypass) {
    ipc::Writer w;
    w.u32(slot);
    int32_t status = 0;
    if (!simple(ipc::Op::GetBypass, w.data(), &status)) return false;
    bypass = status != 0;
    return true;
}

uint32_t PluginHostClient::getLatency(uint32_t slot) {
    ipc::Writer w;
    w.u32(slot);
    int32_t status = 0;
    if (!simple(ipc::Op::GetLatency, w.data(), &status) || status < 0) return 0;
    return static_cast<uint32_t>(status);
}

bool PluginHostClient::setEditorQuarantine(const std::string& patternsCsv) {
    ipc::Writer w;
    w.str(patternsCsv);
    int32_t status = 0;
    return simple(ipc::Op::SetEditorQuarantine, w.data(), &status) && status == 1;
}

bool PluginHostClient::showEditor(uint32_t slot, const std::string& title) {
    ipc::Writer w;
    w.u32(slot);
    w.str(title);
    int32_t status = 0;
    return simple(ipc::Op::ShowEditor, w.data(), &status) && status == 1;
}

bool PluginHostClient::closeEditor(uint32_t slot) {
    ipc::Writer w;
    w.u32(slot);
    int32_t status = 0;
    return simple(ipc::Op::CloseEditor, w.data(), &status) && status == 1;
}

bool PluginHostClient::isEditorOpen(uint32_t slot) {
    ipc::Writer w;
    w.u32(slot);
    int32_t status = 0;
    return simple(ipc::Op::IsEditorOpen, w.data(), &status) && status == 1;
}

bool PluginHostClient::savePreset(uint32_t slot, const std::string& path) {
    ipc::Writer w;
    w.u32(slot);
    w.str(path);
    int32_t status = 0;
    return simple(ipc::Op::SavePreset, w.data(), &status) && status == 1;
}

bool PluginHostClient::loadPreset(uint32_t slot, const std::string& path) {
    ipc::Writer w;
    w.u32(slot);
    w.str(path);
    int32_t status = 0;
    return simple(ipc::Op::LoadPreset, w.data(), &status) && status == 1;
}

bool PluginHostClient::setStage(uint32_t slot, int stage) {
    ipc::Writer w;
    w.u32(slot);
    w.i32(stage);
    int32_t status = 0;
    return simple(ipc::Op::SetStage, w.data(), &status) && status == 1;
}

int PluginHostClient::getStage(uint32_t slot) {
    ipc::Writer w;
    w.u32(slot);
    int32_t status = 0;
    if (!simple(ipc::Op::GetStage, w.data(), &status)) return -1;
    return status;
}

bool PluginHostClient::updateFormat(double sampleRate, uint32_t maxBlockSize) {
    ipc::Writer w;
    w.f64(sampleRate);
    w.u32(maxBlockSize);
    int32_t status = 0;
    return simple(ipc::Op::UpdateFormat, w.data(), &status) && status == 1;
}

bool PluginHostClient::setChannelHint(uint32_t channels) {
    ipc::Writer w;
    w.u32(channels);
    int32_t status = 0;
    return simple(ipc::Op::SetChannelHint, w.data(), &status) && status == 1;
}

int PluginHostClient::scanPlugins(const std::string& extraDirsJson, bool deepScan) {
    ipc::Writer w;
    w.str(extraDirsJson);
    w.u8(deepScan ? 1 : 0);
    int32_t status = 0;
    if (!simple(ipc::Op::Scan, w.data(), &status)) return 0;
    return status;
}

int PluginHostClient::scanBegin(const std::string& extraDirsJson, bool deepScan) {
    ipc::Writer w;
    w.str(extraDirsJson);
    w.u8(deepScan ? 1 : 0);
    int32_t status = 0;
    if (!simple(ipc::Op::ScanBegin, w.data(), &status, 8000)) return 0;
    return status;
}

int PluginHostClient::scanStep(int maxItems) {
    ipc::Writer w;
    w.i32(maxItems);
    int32_t status = 0;
    if (!simple(ipc::Op::ScanStep, w.data(), &status, 8000)) return 0;
    return status;
}

int PluginHostClient::scanEnd() {
    int32_t status = 0;
    if (!simple(ipc::Op::ScanEnd, {}, &status, 8000)) return 0;
    return status;
}

int PluginHostClient::scanProcessed() {
    std::string body;
    int32_t status = 0;
    if (!request(ipc::Op::ScanProgress, {}, &body, &status) ||
        body.size() != sizeof(int32_t) * 2) {
        return -1;
    }
    int32_t processed = 0;
    std::memcpy(&processed, body.data(), sizeof(processed));
    return processed;
}

int PluginHostClient::scanTotal() {
    std::string body;
    int32_t status = 0;
    if (!request(ipc::Op::ScanProgress, {}, &body, &status) ||
        body.size() != sizeof(int32_t) * 2) {
        return -1;
    }
    int32_t total = 0;
    std::memcpy(&total, body.data() + sizeof(int32_t), sizeof(total));
    return total;
}

int PluginHostClient::getScannedCount() {
    int32_t status = 0;
    if (!simple(ipc::Op::GetScanCount, {}, &status)) return 0;
    return status;
}

std::string PluginHostClient::getScannedItemJson(uint32_t index) {
    ipc::Writer w;
    w.u32(index);
    std::string body;
    int32_t status = 0;
    if (!request(ipc::Op::GetScanItem, w.data(), &body, &status) || status != 1) return "{}";
    return body;
}

std::string PluginHostClient::getAllScannedJson() {
    std::string body;
    int32_t status = 0;
    if (!request(ipc::Op::GetAllScanned, {}, &body, &status) || status != 1) return "[]";
    return body;
}

} // namespace auradsp
