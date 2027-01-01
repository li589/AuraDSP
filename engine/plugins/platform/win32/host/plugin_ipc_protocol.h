#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#include "platform/port/module.h"
#include "plugins/plugin_limits.h"

namespace auradsp {
namespace ipc {

constexpr uint32_t kMagic = 0x41555241u;   // "AURA"
/* v5（2026-11-04）：Op::QueryMetadata 响应改为「u32 count + count × RemotePluginInfo」，
 * 深扫不再只服务 32 位 VST2 —— 引擎侧把深扫统一按位数分派给宿主，VST3 一包多插件
 * 也要能一次返回多条。引擎与宿主必须同版本；旧宿主进程会被 Hello 版本检查拒掉并重启。
 * v6（2026-12-28，A-10）：新增 Op::LoadTrusted / Op::QueryMetadataTrusted，
 * 携带 Dart 信任身份到宿主进程，宿主在真正 module_open 前按句柄复核并锁定。 */
constexpr uint32_t kProtocolVersion = 6u;
/* 单次元数据查询允许返回的最大条目数（防御畸形/恶意响应）。 */
constexpr uint32_t kMaxMetadataBatch = 512u;
/* 槽位数与总线通道上限来自 plugins/plugin_limits.h（唯一定义处）。 */
constexpr uint32_t kMaxSlots = auradsp::limits::kMaxSlots;
constexpr uint32_t kChannels = auradsp::limits::kBusChannels;
constexpr uint32_t kTransportFrames = 128u;
constexpr uint32_t kRingBlocks = 16u;
constexpr uint32_t kMaxScannedPlugins = auradsp::limits::kMaxScannedPlugins;
constexpr size_t kMaxControlPayload = 32u * 1024u * 1024u;

enum class Op : uint32_t {
    Hello = 1,
    Ping = 2,
    /* Scan*（v5 起降级为诊断用途）：引擎侧扫描已改为「本地 enumerate + 快扫，
     * 深扫按候选位数调 QueryMetadata」，不再整轮委托宿主（见
     * docs/20-执行/插件扫描归属重构与崩溃隔离-2026-11-04.md）。宿主仍保留实现。 */
    Scan = 3,
    ScanBegin = 4,
    ScanStep = 5,
    ScanEnd = 6,
    ScanProgress = 7,
    GetScanCount = 8,
    GetScanItem = 9,
    GetAllScanned = 10,
    Load = 11,
    Unload = 12,
    SetBypass = 13,
    GetBypass = 14,
    GetLatency = 15,
    GetStatus = 16,
    ShowEditor = 17,
    CloseEditor = 18,
    IsEditorOpen = 19,
    SavePreset = 20,
    LoadPreset = 21,
    SetStage = 22,
    GetStage = 23,
    UpdateFormat = 24,
    Shutdown = 25,
    SetChannelHint = 26,
    /* 深扫查询（v4 引入，v5 改多条目）：payload = path，response = u32 count +
     * count × RemotePluginInfo。宿主用 driver->queryMetadata 直接产出，不建实例、
     * 不占槽。count 上限 kMaxMetadataBatch。 */
    QueryMetadata = 27,
    /* PLUG-ISO-1（v5 兼容追加，不升版本）：payload = str（close 名单
     * CSV 原文）。宿主据此落其实自身进程的 editor quarantine 全局，
     * 使「跳过插件自身 teardown」的特殊卸载在隔离进程内同口径
     * 生效。旧宿主不认识此 op 时回 status=0，客户端按失败处理。 */
    SetEditorQuarantine = 28,
    /* A-10（v6，2026-12-28）：可信加载/可信元数据查询。payload 在旧
     * Load/QueryMetadata 之后追加可信身份字段；宿主在 prepareInstance /
     * queryMetadata 周围设置线程局部 platform::ModuleTrustedIdentity，module_open_utf8
     * 按句柄锁定并复核身份。 */
    LoadTrusted = 29,
    QueryMetadataTrusted = 30,
};

enum class HostState : uint32_t {
    Starting = 0,
    Ready = 1,
    Stopping = 2,
    Failed = 3,
};

struct MsgHeader {
    uint32_t magic;
    uint16_t version;
    uint16_t op;
    uint32_t payloadSize;
    uint32_t requestId;
};

struct MsgResponse {
    uint32_t magic;
    uint16_t version;
    uint16_t reserved;
    int32_t status;
    uint32_t payloadSize;
};

struct AudioBlock {
    uint64_t seq;
    uint32_t frames;
    uint32_t reserved;
    float samples[kChannels][kTransportFrames];
};

constexpr uint32_t packTransportFlags(uint32_t channels, uint32_t mask) {
    return (channels & 0xFFu) | ((mask & 0xFFu) << 8);
}

constexpr uint32_t unpackTransportChannels(uint32_t flags) {
    const uint32_t channels = flags & 0xFFu;
    return channels == 0 ? 2u : (channels > kChannels ? kChannels : channels);
}

constexpr uint32_t unpackTransportMask(uint32_t flags) {
    const uint32_t mask = (flags >> 8) & 0xFFu;
    return mask == 0 ? 0xFFu : mask;
}

struct SlotAudioRing {
    alignas(64) std::atomic<uint32_t> inputWrite{0};
    std::atomic<uint32_t> inputRead{0};
    std::atomic<uint32_t> outputWrite{0};
    std::atomic<uint32_t> outputRead{0};
    std::atomic<uint64_t> inputOverflows{0};
    std::atomic<uint64_t> outputOverflows{0};
    std::atomic<uint64_t> chunksIn{0};
    std::atomic<uint64_t> chunksOut{0};
    std::atomic<uint32_t> editorOpen{0};
    alignas(64) AudioBlock input[kRingBlocks];
    alignas(64) AudioBlock output[kRingBlocks];
};

struct SharedAudio {
    uint32_t magic = kMagic;
    uint32_t version = kProtocolVersion;
    uint32_t maxSlots = kMaxSlots;
    uint32_t transportFrames = kTransportFrames;
    std::atomic<uint32_t> hostState{static_cast<uint32_t>(HostState::Starting)};
    std::atomic<uint32_t> hostPid{0};
    std::atomic<uint64_t> hostStartCount{0};
    SlotAudioRing slots[kMaxSlots];
};

static_assert(std::atomic<uint32_t>::is_always_lock_free, "IPC requires lock-free uint32 atomics");
static_assert(std::atomic<uint64_t>::is_always_lock_free, "IPC requires lock-free uint64 atomics");

struct RemotePluginInfo {
    char path[1024] = {};
    char id[256] = {};
    char name[256] = {};
    char bundleName[256] = {};
    char vendor[256] = {};
    char version[64] = {};
    char category[256] = {};
    char description[512] = {};
    char errorMessage[512] = {};
    uint32_t format = 0;
    uint32_t latency = 0;
    uint32_t is64Bit = 1;
    uint32_t isCompatible = 1;
    uint32_t inputBuses = 0;
    uint32_t outputBuses = 0;
    uint32_t auxInputBuses = 0;
    uint32_t auxOutputBuses = 0;
    uint32_t mainInChannels = 0;
    uint32_t mainOutChannels = 0;
};

inline void copyFixed(char* dst, size_t cap, const std::string& src) {
    if (!dst || cap == 0) return;
    const size_t n = src.size() < cap - 1 ? src.size() : cap - 1;
    if (n) std::memcpy(dst, src.data(), n);
    dst[n] = '\0';
}

class Writer {
public:
    void u8(uint8_t v) { m_data.push_back(v); }
    void u32(uint32_t v) { raw(&v, sizeof(v)); }
    void i32(int32_t v) { raw(&v, sizeof(v)); }
    void u64(uint64_t v) { raw(&v, sizeof(v)); }
    void f64(double v) { raw(&v, sizeof(v)); }
    void str(const std::string& v) {
        u32(static_cast<uint32_t>(v.size()));
        if (!v.empty()) raw(v.data(), v.size());
    }
    void bytes(const void* p, size_t n) { raw(p, n); }

    const std::vector<uint8_t>& data() const { return m_data; }
    std::vector<uint8_t>& data() { return m_data; }

private:
    void raw(const void* p, size_t n) {
        const auto* b = static_cast<const uint8_t*>(p);
        m_data.insert(m_data.end(), b, b + n);
    }

    std::vector<uint8_t> m_data;
};

class Reader {
public:
    Reader(const void* data, size_t size)
        : m_data(static_cast<const uint8_t*>(data)), m_size(size) {}

    bool ok() const { return m_ok; }

    bool u8(uint8_t& v) { return raw(&v, sizeof(v)); }
    bool u32(uint32_t& v) { return raw(&v, sizeof(v)); }
    bool i32(int32_t& v) { return raw(&v, sizeof(v)); }
    bool u64(uint64_t& v) { return raw(&v, sizeof(v)); }
    bool f64(double& v) { return raw(&v, sizeof(v)); }
    bool str(std::string& v, uint32_t maxLen = kMaxControlPayload) {
        uint32_t n = 0;
        if (!u32(n) || n > maxLen || n > m_size - m_off) {
            m_ok = false;
            return false;
        }
        v.assign(reinterpret_cast<const char*>(m_data + m_off), n);
        m_off += n;
        return true;
    }
    bool bytes(void* out, size_t n) { return raw(out, n); }

private:
    bool raw(void* out, size_t n) {
        if (!m_ok || n > m_size - m_off) {
            m_ok = false;
            return false;
        }
        std::memcpy(out, m_data + m_off, n);
        m_off += n;
        return true;
    }

    const uint8_t* m_data = nullptr;
    size_t m_size = 0;
    size_t m_off = 0;
    bool m_ok = true;
};

/* A-10：可信身份跨进程序列化（与 Writer/Reader 同源，引擎与宿主同版本）。 */
inline void writeTrustedIdentity(Writer& w, const platform::ModuleTrustedIdentity& t) {
    w.str(t.resolvedPath);
    w.str(t.binaryPath);
    w.u8(t.isDirectory ? 1 : 0);
    w.u64(t.size);
    w.u64(t.modifiedUs);
    w.u64(t.changedUs);
    w.u32(t.mode);
    w.u8(t.hasBinary ? 1 : 0);
    w.u64(t.binarySize);
    w.u64(t.binaryModifiedUs);
    w.u64(t.binaryChangedUs);
    w.u32(t.binaryMode);
}

inline bool readTrustedIdentity(Reader& r, platform::ModuleTrustedIdentity& t) {
    uint8_t isDirectory = 0;
    uint8_t hasBinary = 0;
    if (!r.str(t.resolvedPath) || !r.str(t.binaryPath) ||
        !r.u8(isDirectory) || !r.u64(t.size) || !r.u64(t.modifiedUs) ||
        !r.u64(t.changedUs) || !r.u32(t.mode) || !r.u8(hasBinary) ||
        !r.u64(t.binarySize) || !r.u64(t.binaryModifiedUs) ||
        !r.u64(t.binaryChangedUs) || !r.u32(t.binaryMode)) {
        return false;
    }
    t.isDirectory = isDirectory != 0;
    t.hasBinary = hasBinary != 0;
    return true;
}

} // namespace ipc
} // namespace auradsp
