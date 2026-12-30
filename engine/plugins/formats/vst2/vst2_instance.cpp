/*
 * vst2_instance.cpp — VST2 插件实例（2026-11-03）。
 *
 * 设计约束（与 VST3/CLAP 同构）：
 *   - 生命周期/dispatcher/编辑器调用走按模块共享的 ModulePumpThread；
 *   - processReplacing 直接在音频线程调用，不排队；
 *   - audioMaster 回调只读原子/常量，不加锁、不分配、不做 IO；
 *   - 卸载超时走 abandoned 隔离区，绝不强释放可能仍被插件线程引用的模块。
 *
 * 编译头：vendor/plugin-api/vst2/vst.h（Xaymar 净室，BSD-3-Clause）。
 * 注意该头的 vst_host_callback_t 在 32 位下把 value 声明成 int64_t，
 * 本文件的 hostCallback 必须用 intptr_t 自定义签名（ADR-013 D-1a）。
 */

#include "vst2_instance.h"

// Windows 的 min/max 宏会破坏 std::min/std::max；host 目标没有强制 shim，
// 必须在本 TU 内先关掉。
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "debug_log.h"
#include "module_pump.h"
#include "platform/port/module.h"
#include "plugin_metadata_util.h"
#include "plugins/plugin_limits.h"
#include "plugins/formats/transport_clock.h"
#include "plugins/preset_io.h"
#include "win32_util.h"

#include "vst2/vst.h"

#if defined(_WIN32)
#include <windows.h>
#endif  // 非 Windows：Win32 类型/惰性 API 由 platform/posix 兼容层提供

#include <algorithm>
#include <cmath>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

namespace auradsp {
namespace {

namespace fs = std::filesystem;

#pragma pack(push, 8)
struct Vst2TimeInfo {
    double samplePos;
    double sampleRate;
    double nanoSeconds;
    double ppqPos;
    double tempo;
    double barStartPos;
    double cycleStartPos;
    double cycleEndPos;
    int32_t timeSigNumerator;
    int32_t timeSigDenominator;
    int32_t smpteOffset;
    int32_t smpteFrameRate;
    int32_t samplesToNextClock;
    int32_t flags;
};
#pragma pack(pop)

using VstPluginMainProc = vst_effect_t*(VST_FUNCTION_INTERFACE*)(vst_host_callback_t);

class Vst2Instance;

/* VSTPluginMain 构造期间 AEffect 尚不存在，回调里的 effect 可能为空；
 * 此时用 thread_local 指向正在构造的实例（PLG-45：全局后备会在并发
 * load 时串扰到另一实例，已移除——插件后台线程在构造期的回调拿不到
 * 身份时按未知处理，返回 0 是安全退化）。 */
thread_local Vst2Instance* g_constructing = nullptr;

#if defined(_MSC_VER)
static vst_effect_t* safeCallMainProc(VstPluginMainProc proc, vst_host_callback_t cb) {
    __try {
        return proc(cb);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        AURADSP_WARN("[DBG VST2] VSTPluginMain triggered SEH exception!");
        return nullptr;
    }
}

static intptr_t safeCallDispatcher(vst_effect_t* effect, int32_t opcode, int32_t index,
                                   intptr_t value, void* ptr, float opt) {
    __try {
        if (!effect || !effect->control) return 0;
        return effect->control(effect, opcode, index, value, ptr, opt);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        // 此处必须用 printf 形态：流式 AURADSP_WARN_S 在 ON 构建下会
        // 在本函数内展开 std::ostringstream（需要对象展开的对象），
        // 与 __try 同函数即触发 MSVC C2712——这是 ON 构建从未进过
        // CI 时埋下的潜伏编译错误，2026-11-08 由 S2 的 J5 ON 步骤
        // 首次实跑抓出。OFF 构建下两者都是 ((void)0)，无差别。
        AURADSP_WARN("[DBG VST2] dispatcher triggered SEH exception on opcode %d",
                     static_cast<int>(opcode));
        return 0;
    }
}

static void safeCallProcessFloat(vst_effect_process_float_t proc, vst_effect_t* effect,
                                 const float* const* inputs, float** outputs, int32_t frames) {
    __try {
        proc(effect, inputs, outputs, frames);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        AURADSP_WARN("[DBG VST2] processFloat triggered SEH exception!");
    }
}

static void safeCallProcess(vst_effect_process_t proc, vst_effect_t* effect,
                            const float* const* inputs, float** outputs, int32_t frames) {
    __try {
        proc(effect, inputs, outputs, frames);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        AURADSP_WARN("[DBG VST2] process triggered SEH exception!");
    }
}

static float safeCallGetParameter(vst_effect_get_parameter_t proc, vst_effect_t* effect,
                                  uint32_t index) {
    __try {
        return proc(effect, index);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 0.0f;
    }
}

static void safeCallSetParameter(vst_effect_set_parameter_t proc, vst_effect_t* effect,
                                 uint32_t index, float value) {
    __try {
        proc(effect, index, value);
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
}
#else
static vst_effect_t* safeCallMainProc(VstPluginMainProc proc, vst_host_callback_t cb) {
    try {
        return proc(cb);
    } catch (...) {
        return nullptr;
    }
}

static intptr_t safeCallDispatcher(vst_effect_t* effect, int32_t opcode, int32_t index,
                                   intptr_t value, void* ptr, float opt) {
    try {
        if (!effect || !effect->control) return 0;
        return effect->control(effect, opcode, index, value, ptr, opt);
    } catch (...) {
        return 0;
    }
}

static void safeCallProcessFloat(vst_effect_process_float_t proc, vst_effect_t* effect,
                                 const float* const* inputs, float** outputs, int32_t frames) {
    try {
        proc(effect, inputs, outputs, frames);
    } catch (...) {}
}

static void safeCallProcess(vst_effect_process_t proc, vst_effect_t* effect,
                            const float* const* inputs, float** outputs, int32_t frames) {
    try {
        proc(effect, inputs, outputs, frames);
    } catch (...) {}
}

static float safeCallGetParameter(vst_effect_get_parameter_t proc, vst_effect_t* effect,
                                  uint32_t index) {
    try {
        return proc(effect, index);
    } catch (...) {
        return 0.0f;
    }
}

static void safeCallSetParameter(vst_effect_set_parameter_t proc, vst_effect_t* effect,
                                 uint32_t index, float value) {
    try {
        proc(effect, index, value);
    } catch (...) {}
}
#endif

void copyHostString(void* dst, intptr_t capHint, const char* src) {
    if (!dst) return;
    char* out = static_cast<char*>(dst);
    if (!src || !*src) {
        out[0] = '\0';
        return;
    }
    size_t cap = (capHint > 0) ? static_cast<size_t>(capHint) : 64;
    if (cap > 256) cap = 256;
    size_t len = std::strlen(src);
    if (len >= cap) len = cap - 1;
    std::memcpy(out, src, len);
    out[len] = '\0';
}

std::string trimTrailingZeros(const std::string& s) {
    std::string out = s;
    while (!out.empty() && out.back() == '0') out.pop_back();
    while (!out.empty() && out.back() == '.') out.pop_back();
    return out.empty() ? "0" : out;
}

std::string formatVst2Version(int32_t v) {
    if (v <= 0) return {};
    if (v < 1000) return std::to_string(v);
    const int major = v / 1000;
    const int minor = (v % 1000) / 100;
    const int patch = (v % 100) / 10;
    const int build = v % 10;
    char buf[64] = {};
    std::snprintf(buf, sizeof(buf), "%d.%d.%d.%d", major, minor, patch, build);
    return trimTrailingZeros(buf);
}

const char* categoryName(int32_t category) {
    switch (category) {
        case VST_EFFECT_CATEGORY_EFFECT: return "AudioEffect";
        case VST_EFFECT_CATEGORY_INSTRUMENT: return "Instrument";
        case VST_EFFECT_CATEGORY_METERING: return "Analyzer";
        case VST_EFFECT_CATEGORY_MASTERING: return "Mastering";
        case VST_EFFECT_CATEGORY_SPATIAL: return "Spatial";
        case VST_EFFECT_CATEGORY_DELAY_OR_ECHO: return "Delay";
        default: return "AudioEffect";
    }
}

constexpr char kAur2Magic[4] = {'A', 'U', 'R', '2'};
constexpr uint32_t kAur2Version = 1;
constexpr uint32_t kAur2KindChunk = 0;
constexpr uint32_t kAur2KindParams = 1;

struct Aur2Header {
    char magic[4];
    uint32_t version;
    uint32_t kind;
    uint32_t uniqueId;
    uint32_t payloadSize;
};
static_assert(sizeof(Aur2Header) == 20, "AUR2 header must stay 20 bytes");

class Vst2Instance final : public IPluginInstance {
public:
    Vst2Instance() = default;

    ~Vst2Instance() override { unload(); }

    // PLG-11: per-instance DLL-directory hold; setup/release pair once
    // per instance regardless of repeated showEditor calls.
    void acquireDllDirs(const std::string& path) {
        if (m_dllDirsHeld) return;
        setupPluginDllDirectories(path);
        m_dllDirsPath = path;
        m_dllDirsHeld = true;
    }
    void releaseDllDirs() {
        if (!m_dllDirsHeld) return;
        m_dllDirsHeld = false;
        releasePluginDllDirectories(m_dllDirsPath);
    }
    bool m_dllDirsHeld = false;
    std::string m_dllDirsPath;

    bool load(const std::string& path, const std::string& pluginId,
              const PluginMetadata* scanSeed = nullptr) override {
        unload();

        m_meta = PluginMetadata{};
        /* 快扫种子是文件头启发式，不进加载路；深扫种子维持 B1「种子为准」。
         * （VST2 的 fillMetadataFromEffect 本就直接赋值覆盖，此处一致化。） */
        if (scanSeed && !scanSeed->fromQuickScan) seedMetadataFromScan(m_meta, *scanSeed);
        m_meta.path = path;
        m_meta.format = PluginFormat::VST2;
        m_meta.bundleName = fs::path(path).stem().string();
        m_pluginDir = fs::path(path).parent_path().string();
        m_editorTitle.clear();
        m_busInfo = PluginBusInfo{};

        std::error_code ec;
        if (path.empty() || fs::is_directory(path, ec)) {
            return fail("Invalid VST2 path");
        }
        if (!fs::is_regular_file(path, ec)) {
            return fail("VST2 file not found");
        }

        acquireDllDirs(path);

        const std::wstring wpath = utf8ToWide(path);
        const int hostBits = (sizeof(void*) == 8) ? 64 : 32;
        const int binBits = pluginBinaryBitness(wpath);
        const PluginBinaryArch binArch = pluginBinaryArch(wpath);
        m_meta.is64Bit = (binBits != 32);
        m_meta.binaryArch = pluginBinaryArchName(binArch);
        if (binBits != 0 && binBits != hostBits) {
            releaseDllDirs();
            return fail(hostBits == 64
                            ? "32 位插件无法在 64 位宿主加载：请使用 32 位位桥宿主"
                            : "64 位插件无法在 32 位位桥宿主加载");
        }
        if (binArch != PluginBinaryArch::Unknown && binArch != hostNativeArch()) {
            releaseDllDirs();
            return fail(std::string(pluginBinaryArchName(binArch)) +
                        " 插件无法在 " + hostNativeArchName() + " 宿主加载");
        }
        if (!peHasVst2Entry(wpath)) {
            releaseDllDirs();
            return fail("Not a VST2 plugin (missing VSTPluginMain/main export)");
        }

        m_module = platform::module_open_utf8(path.c_str());
        if (!m_module) {
            releaseDllDirs();
            return fail("Failed to load VST2 DLL: " +
                        std::string(platform::module_last_error_text()));
        }
        // PLG-60：VST2 实例层接管 token 后一律 Abandon（含未走到
        // VSTPluginMain 的失败路径，保持旧 module_abandon 行为）；
        // 释放只走 module_release，由 port 层强制不真卸载。
        platform::module_mark_abandoned(m_module);

        auto mainProc = reinterpret_cast<VstPluginMainProc>(
            platform::module_symbol(m_module, "VSTPluginMain"));
        if (!mainProc) {
            mainProc = reinterpret_cast<VstPluginMainProc>(
                platform::module_symbol(m_module, "main"));
        }
        if (!mainProc) {
            platform::module_release(m_module);
            releaseDllDirs();
            return fail("Missing VSTPluginMain/main export in VST2 binary");
        }

        m_moduleKey = normalizeModuleKey(wpath);
        m_pump = ModulePumpThread::acquire(m_moduleKey);
        if (!m_pump || !m_pump->isReady()) {
            m_pump.reset();
            platform::module_release(m_module);
            releaseDllDirs();
            return fail("VST2 main thread failed to start");
        }

        bool ok = false;
        const bool ran = m_pump->postTaskAndWait(
            [&]() {
                Vst2Instance* previousConstructing = g_constructing;
                g_constructing = this;
                vst_effect_t* effect = safeCallMainProc(
                    mainProc, reinterpret_cast<vst_host_callback_t>(&Vst2Instance::hostCallback));
                g_constructing = previousConstructing;

                if (!effect || effect->magic_number != static_cast<int32_t>(VST_MAGICNUMBER) ||
                    !effect->control) {
                    m_meta.isCompatible = false;
                    m_meta.errorMessage = "Invalid VST2 AEffect (magic mismatch)";
                    return;
                }

                m_effect = effect;
                effect->_unknown_00 = this;

                dispatch(VST_EFFECT_OPCODE_CREATE);
                dispatch(VST_EFFECT_OPCODE_SET_SAMPLE_RATE, 0, 0, nullptr,
                         static_cast<float>(m_sampleRate));
                dispatch(VST_EFFECT_OPCODE_SET_BLOCK_SIZE, 0,
                         static_cast<intptr_t>(m_maxBlockSize));

                fillMetadataFromEffect();
                if (!m_meta.isCompatible) return;
                ok = true;
            },
            15000);

        if (!ran) {
            m_threadAbandoned.store(true, std::memory_order_release);
            AURADSP_WARN("[DBG VST2] load task timed out; abandoning instance");
            return false;
        }
        if (!ok) {
            cleanupAfterFailedLoad();
            return false;
        }

        if (!pluginId.empty() && !m_meta.id.empty() && pluginId != m_meta.id) {
            cleanupAfterFailedLoad();
            return fail("VST2 plugin id mismatch");
        }

        m_loaded.store(true, std::memory_order_release);
        return true;
    }

    void unload() override {
        if (m_threadAbandoned.load(std::memory_order_acquire)) {
            // PLG-51: abandoned instance -- pump thread may still be
            // inside plugin code. Skip every teardown touch (editor,
            // dispatcher, module, DLL directories); the manager
            // quarantines the whole instance.
            m_active.store(false, std::memory_order_release);
            m_loaded.store(false, std::memory_order_release);
            m_effect = nullptr;
            if (m_module) {
                platform::module_mark_abandoned(m_module);
                platform::module_release(m_module);
            }
            m_pump.reset();
            return;
        }
        closeEditor();

        if (m_effect && m_pump && m_pump->isReady() &&
            !m_threadAbandoned.load(std::memory_order_acquire)) {
            // [2026-12-10 Carla 定罪] 停信号只在仍激活时发：引擎卸载流程
            // 通常已先 deactivate()，此处再无条件重发 PROCESS_END +
            // SUSPEND_RESUME(0) 会让 DPF 类插件（Carla）在已停用状态收到
            // 停用调用，carla-vst.cpp:391 断言 fIsActive 后连环 abort。
            const bool wasActive = m_active.load(std::memory_order_acquire);
            const bool done = m_pump->postTaskAndWait(
                [this, wasActive]() {
                    if (!m_effect) return;
                    if (wasActive) {
                        dispatch(VST_EFFECT_OPCODE_PROCESS_END);
                        dispatch(VST_EFFECT_OPCODE_SUSPEND_RESUME, 0, 0);
                    }
                    dispatch(VST_EFFECT_OPCODE_DESTROY);
                    m_effect = nullptr;
                },
                3000);
            if (!done) {
                m_threadAbandoned.store(true, std::memory_order_release);
                AURADSP_WARN("[DBG VST2] unload task timed out; leaking module (quarantine)");
            }
        }

        m_active.store(false, std::memory_order_release);
        m_loaded.store(false, std::memory_order_release);

        if (!m_threadAbandoned.load(std::memory_order_acquire)) {
            if (m_module) {
                // 2026-12-10 定罪：已实例化模块禁止真卸载（dlclose 后
                // DPF/JUCE 系插件的进程级状态销毁会毒化宿主 GLib），
                // token 已标记 Abandon，module_release 只登记泄漏。
                platform::module_release(m_module);
            }
            m_effect = nullptr;
            m_pump.reset();
        } else {
            // 挂死线程仍可能引用 module/effect；只断开本实例的引用，不释放。
            m_effect = nullptr;
            m_pump.reset();
            if (m_module) {
                platform::module_mark_abandoned(m_module);
                platform::module_release(m_module);
            }
        }

        releaseDllDirs();
    }

    bool activate(double sampleRate, uint32_t maxBlockSize) override {
        if (!m_loaded.load(std::memory_order_acquire) || !m_effect) return false;
        if (m_threadAbandoned.load(std::memory_order_acquire)) return false;

        m_sampleRate = sampleRate;
        m_maxBlockSize = maxBlockSize > 0 ? maxBlockSize : 1024;
        ensureScratch(m_maxBlockSize);

        if (!m_pump || !m_pump->isReady()) {
            // PLG-51: task never submitted -- recoverable, do not
            // permanently quarantine the instance.
            return false;
        }
        bool ok = false;
        ModulePumpThread::TaskOutcome outcome =
            ModulePumpThread::TaskOutcome::CancelledBeforeStart;
        // [2026-12-10 Carla 定罪] 已激活时先补一个完整停用序列再激活：
        // 链重建（采样率/后端切换）可能对已激活实例再调 activate()，
        // DPF 类插件断言 activate 要求 !fIsActive（:958）。
        const bool wasActive = m_active.load(std::memory_order_acquire);
        const bool ran = m_pump->postTaskAndWait(
                             [&, wasActive]() {
                                 if (wasActive) {
                                     dispatch(VST_EFFECT_OPCODE_PROCESS_END);
                                     dispatch(VST_EFFECT_OPCODE_SUSPEND_RESUME, 0, 0);
                                 }
                                 dispatch(VST_EFFECT_OPCODE_SET_SAMPLE_RATE, 0, 0, nullptr,
                                          static_cast<float>(m_sampleRate));
                                 dispatch(VST_EFFECT_OPCODE_SET_BLOCK_SIZE, 0,
                                          static_cast<intptr_t>(m_maxBlockSize));
                                 dispatch(VST_EFFECT_OPCODE_SUSPEND_RESUME, 0, 1);
                                 dispatch(VST_EFFECT_OPCODE_PROCESS_BEGIN);
                                 m_latency.store(
                                     m_effect && m_effect->delay > 0
                                         ? static_cast<uint32_t>(m_effect->delay)
                                         : 0u,
                                     std::memory_order_release);
                                 ok = true;
                             },
                             10000, &outcome);
        /* T7（2026-12-17，owner 裁定 A）：CancelledBeforeStart = 任务从未
         * 执行（队列满/泵停/超时前取消），捕获栈未被触碰，实例可恢复，
         * 不再永久隔离。Ran/RanLate 都表示任务已执行并返回；Threw 才是
         * 真实执行失败（实例状态可能半更新）。 */
        const bool executed = ran ||
            outcome == ModulePumpThread::TaskOutcome::RanLate;
        if (!executed &&
            outcome == ModulePumpThread::TaskOutcome::CancelledBeforeStart) {
            /* RV18-ENG-12：任务从未执行，插件状态未变——已激活实例仍在
             * processing，m_active 必须保持 wasActive，否则 deactivate
             * 早退、unload 跳过停序列直接 DESTROY、重试 activate 不发
             * 停序列（DPF/Carla 断言面）。 */
            m_active.store(wasActive, std::memory_order_release);
            return false;
        }
        if (!executed || !ok) {
            // Timed out mid-sequence: plugin may be suspended while
            // m_active still reads true -- clear it so process()
            // never calls into a half-stopped effect.
            m_active.store(false, std::memory_order_release);
            m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }

        m_active.store(true, std::memory_order_release);
        return true;
    }

    void deactivate() override {
        // [2026-12-10 Carla 定罪] 未激活直接返回：重复 deactivate 会让
        // DPF 类插件断言 fIsActive（:967 / carla-vst.cpp:391）。
        if (!m_active.load(std::memory_order_acquire)) return;
        if (m_loaded.load(std::memory_order_acquire) && m_effect && m_pump &&
            m_pump->isReady() && !m_threadAbandoned.load(std::memory_order_acquire)) {
            ModulePumpThread::TaskOutcome outcome =
                ModulePumpThread::TaskOutcome::CancelledBeforeStart;
            const bool done = m_pump->postTaskAndWait(
                [this]() {
                    dispatch(VST_EFFECT_OPCODE_PROCESS_END);
                    dispatch(VST_EFFECT_OPCODE_SUSPEND_RESUME, 0, 0);
                },
                3000, &outcome);
            // T7：只有真实执行失败（Threw）或泵已毒化才隔离；取消/迟到
            // 的任务要么没触碰实例，要么已完整执行，不能永久误隔离。
            if (!done &&
                (outcome == ModulePumpThread::TaskOutcome::Threw ||
                 m_pump->isAbandoned())) {
                m_threadAbandoned.store(true, std::memory_order_release);
            }
            if (!done &&
                outcome == ModulePumpThread::TaskOutcome::CancelledBeforeStart &&
                !m_threadAbandoned.load(std::memory_order_acquire)) {
                /* M-16/RV18-ENG-12：停序列从未执行，插件仍在 processing；
                 * 保持 m_active=true，让重试 deactivate 或 unload 的停
                 * 序列真正发出，而不是谎报已停。 */
                return;
            }
        }
        m_active.store(false, std::memory_order_release);
    }

    static constexpr int kMaxPluginChannels = auradsp::limits::kVst2ArrayChannels;

    /* 跨实例联动（VB 多组引擎）：源实例 GUI audioMasterAutomate 广播到
     * 本实例，参数按 (index, value) 入开放寻址 seqlock 表；process() 在
     * 音频线程前先 drain 调 setParameter（VST2 标准自动化路径）。 */
    struct AutoEditSlot {
        std::atomic<uint32_t> key{0};
        std::atomic<uint64_t> seq{0};
        std::atomic<float> value{0.0f};
    };
    static constexpr size_t kAutoEditSlots = 256;
    static constexpr uint32_t kAutoEditDraining = 0xFFFFFFFFu;
    AutoEditSlot m_autoEdits[kAutoEditSlots];
    std::atomic<bool> m_autoDrainBusy{false};

    void applyExternalParamEdit(uint32_t paramId, double value) override {
        if (!m_effect || m_effect->num_params <= 0 ||
            paramId >= static_cast<uint32_t>(m_effect->num_params)) {
            return;
        }
        const float v = std::isfinite(value)
                            ? std::clamp(static_cast<float>(value), 0.0f, 1.0f)
                            : 0.0f;
        const uint32_t key = paramId + 1;
        if (key == 0 || key == kAutoEditDraining) return;
        const size_t home =
            (static_cast<size_t>(paramId) * 2654435761u >> 8) &
            (kAutoEditSlots - 1);
        for (size_t i = 0; i < kAutoEditSlots; ++i) {
            auto& s = m_autoEdits[(home + i) & (kAutoEditSlots - 1)];
            const uint32_t cur = s.key.load(std::memory_order_acquire);
            if (cur == key) {
                s.seq.fetch_add(1, std::memory_order_acq_rel);
                s.value.store(v, std::memory_order_release);
                s.seq.fetch_add(1, std::memory_order_release);
                return;
            }
            if (cur == 0) {
                uint32_t expected = 0;
                if (s.key.compare_exchange_strong(expected, key,
                                                  std::memory_order_acq_rel)) {
                    s.seq.fetch_add(1, std::memory_order_acq_rel);
                    s.value.store(v, std::memory_order_release);
                    s.seq.fetch_add(1, std::memory_order_release);
                    return;
                }
                if (expected == key) continue;
            }
        }
    }

    void drainPendingAutomation() {
        if (m_autoDrainBusy.exchange(true, std::memory_order_acq_rel)) return;
        if (m_effect && m_effect->set_parameter) {
            for (size_t i = 0; i < kAutoEditSlots; ++i) {
                auto& s = m_autoEdits[i];
                const uint32_t k = s.key.load(std::memory_order_acquire);
                if (k == 0 || k == kAutoEditDraining) continue;
                uint32_t expected = k;
                if (!s.key.compare_exchange_strong(
                        expected, kAutoEditDraining,
                        std::memory_order_acq_rel,
                        std::memory_order_acquire)) {
                    continue;
                }
                // 认领槽位后写线程不再命中它；仍可能有已取到旧 key 的
                // 写线程正在落值，故用 seqlock 读到稳定值再 setParameter。
                float v = 0.0f;
                bool stable = false;
                for (int tries = 0; tries < 4; ++tries) {
                    const uint64_t a = s.seq.load(std::memory_order_acquire);
                    if (a & 1) continue;
                    v = s.value.load(std::memory_order_acquire);
                    if (s.seq.load(std::memory_order_acquire) == a) {
                        stable = true;
                        break;
                    }
                }
                const uint32_t index = k - 1;
                if (stable && m_effect &&
                    index < static_cast<uint32_t>(m_effect->num_params)) {
                    safeCallSetParameter(m_effect->set_parameter, m_effect,
                                         static_cast<int32_t>(index), v);
                }
                s.key.store(0, std::memory_order_release);
            }
        }
        m_autoDrainBusy.store(false, std::memory_order_release);
    }

    void process(float* const* inChannels, float* const* outChannels,
                 uint32_t numFrames) override {
        if (numFrames == 0 || !outChannels || !outChannels[0]) return;

        const int chHint = std::max(1, std::min(kMaxPluginChannels, m_channelHint.load(std::memory_order_relaxed)));
        if (!m_active.load(std::memory_order_acquire) ||
            m_bypassed.load(std::memory_order_acquire) || !m_effect) {
            copyThrough(inChannels, outChannels, numFrames, chHint);
            return;
        }
        drainPendingAutomation();

        const int totalIn = std::max(0, std::min(kMaxPluginChannels, static_cast<int>(m_effect->num_inputs)));
        const int totalOut = std::max(0, std::min(kMaxPluginChannels, static_cast<int>(m_effect->num_outputs)));
        if (totalOut <= 0 || (!m_effect->process_float && !m_effect->process)) {
            copyThrough(inChannels, outChannels, numFrames, chHint);
            return;
        }

        /* [审查 L9 2026-11-25] numFrames 超 activate 期 scratch 时
         * fallback 缓冲为空指针、会被当声道缓冲交给插件；入口硬门
         * 直通（生产链路由 manager 前置拦截，此门守直调/遗留 ABI）。 */
        if (numFrames > m_zeroBuffer.size() ||
            numFrames > m_discardBuffer.size()) {
            copyThrough(inChannels, outChannels, numFrames, chHint);
            return;
        }

        float* inputs[kMaxPluginChannels] = {};
        float* outputs[kMaxPluginChannels] = {};
        const float* fallbackZero = (m_zeroBuffer.size() >= numFrames) ? m_zeroBuffer.data() : nullptr;
        float* fallbackDiscard = (m_discardBuffer.size() >= numFrames) ? m_discardBuffer.data() : nullptr;

        for (int i = 0; i < totalIn; ++i) {
            if (i < chHint && inChannels && inChannels[i]) {
                inputs[i] = inChannels[i];
            } else if (inChannels && inChannels[0] && i < 2) {
                inputs[i] = inChannels[0];
            } else {
                inputs[i] = const_cast<float*>(fallbackZero);
            }
        }

        for (int i = 0; i < totalOut; ++i) {
            if (i < chHint && outChannels && outChannels[i]) {
                outputs[i] = outChannels[i];
            } else {
                outputs[i] = fallbackDiscard;
            }
        }

        const bool monoOut = (totalOut == 1);
        float* monoScratch = nullptr;
        if (monoOut) {
            if (m_monoScratch.size() < numFrames) {
                copyThrough(inChannels, outChannels, numFrames, chHint);
                return;
            }
            monoScratch = m_monoScratch.data();
            outputs[0] = monoScratch;
        }

        m_inProcess.store(true, std::memory_order_release);
        if (m_effect->process_float) {
            safeCallProcessFloat(m_effect->process_float, m_effect, inputs, outputs,
                                 static_cast<int32_t>(numFrames));
        } else if (m_effect->process) {
            for (int i = 0; i < totalOut; ++i) {
                if (outputs[i] && outputs[i] != fallbackDiscard) {
                    std::memset(outputs[i], 0, numFrames * sizeof(float));
                }
            }
            safeCallProcess(m_effect->process, m_effect, inputs, outputs,
                            static_cast<int32_t>(numFrames));
        }
        m_inProcess.store(false, std::memory_order_release);
        m_continuousSamples += static_cast<int64_t>(numFrames);

        if (monoOut) {
            for (int c = 0; c < chHint; ++c) {
                if (outChannels[c]) {
                    std::memcpy(outChannels[c], monoScratch, numFrames * sizeof(float));
                }
            }
        }

        // 清洗 NaN / Inf 并钳位极限值
        for (int c = 0; c < chHint; ++c) {
            if (!outChannels[c]) continue;
            float* dst = outChannels[c];
            for (uint32_t i = 0; i < numFrames; ++i) {
                const float v = dst[i];
                if (!std::isfinite(v)) {
                    dst[i] = 0.0f;
                } else if (v > 10.0f) {
                    dst[i] = 10.0f;
                } else if (v < -10.0f) {
                    dst[i] = -10.0f;
                }
            }
        }
    }

    bool isLoaded() const override { return m_loaded.load(std::memory_order_acquire); }
    bool isBypassed() const override { return m_bypassed.load(std::memory_order_acquire); }
    void setBypass(bool bypass) override {
        m_bypassed.store(bypass, std::memory_order_release);
    }

    bool bypassApplied() const override {
        // VST2 的旁路是 process 门控的同步标量，store 即已应用。
        return true;
    }
    uint32_t getLatency() const override { return m_latency.load(std::memory_order_acquire); }
    const PluginMetadata& getMetadata() const override { return m_meta; }
    PluginBusInfo busInfo() const override { return m_busInfo; }
    void setChannelHint(int channels) override {
        if (channels < 1) channels = 1;
        if (channels > auradsp::limits::kBusChannelsInt) {
            channels = auradsp::limits::kBusChannelsInt;
        }
        m_channelHint.store(channels, std::memory_order_relaxed);
    }
    bool abandoned() const override {
        return m_threadAbandoned.load(std::memory_order_acquire);
    }

    bool showEditor(const std::string& title = "") override {
        if (!m_loaded.load(std::memory_order_acquire) || !m_effect) return false;
        if (m_threadAbandoned.load(std::memory_order_acquire)) return false;
        if (!(m_effect->flags & VST_EFFECT_FLAG_EDITOR)) return false;

        m_editorTitle = title;
        acquireDllDirs(m_meta.path);
        if (m_editorOpen.load(std::memory_order_acquire) && m_editorHwnd &&
            IsWindow(m_editorHwnd)) {
            ShowWindow(m_editorHwnd, SW_SHOW);
            FlashEditorToFront(m_editorHwnd);
            return true;
        }
        if (!m_pump || !m_pump->isReady()) return false;

        bool ok = false;
        const bool done = m_pump->postTaskAndWait([&]() { ok = showEditorOnPumpThread(); }, 15000);
        if (!done) {
            m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }
        return ok;
    }

    void closeEditor() override {
        if (!m_editorOpen.load(std::memory_order_acquire) && !m_editorHwnd) return;
        if (m_pump && m_pump->isReady()) {
            const bool done =
                m_pump->postTaskAndWait([this]() { closeEditorOnPumpThread(); }, 3000);
            if (!done) m_threadAbandoned.store(true, std::memory_order_release);
        } else {
            m_editorHwnd = nullptr;
            m_editorOpen.store(false, std::memory_order_release);
        }
    }

    bool isEditorOpen() const override {
        // 状态轮询路径：必须非阻塞（同 CLAP，2026-12-09 死锁定罪）。
        return m_editorOpen.load(std::memory_order_acquire) && m_editorHwnd &&
               isWindowAliveNonBlocking(m_editorHwnd);
    }

    void onEditorIdle() override {
        if (!m_effect || !m_editorOpen.load(std::memory_order_acquire)) return;
        dispatch(VST_EFFECT_OPCODE_EDITOR_KEEP_ALIVE);
    }

    void onEditorWmClose() override { closeEditorOnPumpThread(); }

    bool savePreset(const std::string& filePath) override {
        if (!m_loaded.load(std::memory_order_acquire) || !m_effect) return false;
        if (!m_pump || !m_pump->isReady()) return false;

        std::vector<uint8_t> payload;
        uint32_t kind = kAur2KindChunk;
        const bool got = m_pump->postTaskAndWait(
            [&]() {
                if (!m_effect) return;
                drainPendingAutomation();
                void* chunk = nullptr;
                intptr_t size = dispatch(VST_EFFECT_OPCODE_GET_CHUNK_DATA, 1, 0, &chunk);
                if (size <= 0 || !chunk) {
                    size = dispatch(VST_EFFECT_OPCODE_GET_CHUNK_DATA, 0, 0, &chunk);
                }
                if (size > 0 && chunk) {
                    // PLG-46: plugin-reported chunk size is untrusted;
                    // cap before copying (load side caps at 64MiB
                    // file / 256MiB stream -- save uses the same top).
                    if (size > 256LL * 1024 * 1024) return;
                    payload.assign(static_cast<uint8_t*>(chunk),
                                   static_cast<uint8_t*>(chunk) + size);
                    kind = kAur2KindChunk;
                    return;
                }
                // 无 chunk 插件：退化为参数数组。
                kind = kAur2KindParams;
                int32_t count = m_effect->num_params;
                if (count < 0) count = 0;
                if (count > 4096) count = 4096;
                payload.resize(sizeof(uint32_t) + sizeof(float) * static_cast<size_t>(count));
                std::memcpy(payload.data(), &count, sizeof(count));
                for (int32_t i = 0; i < count; ++i) {
                    const float v = m_effect->get_parameter
                                        ? safeCallGetParameter(m_effect->get_parameter, m_effect,
                                                               static_cast<uint32_t>(i))
                                        : 0.0f;
                    std::memcpy(payload.data() + sizeof(uint32_t) + sizeof(float) * i, &v,
                                sizeof(v));
                }
            },
            3000);
        if (!got) {
            m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }
        if (payload.empty()) return false;

        fs::path p(filePath);
        std::error_code ec;
        if (p.has_parent_path() && !fs::exists(p.parent_path(), ec)) {
            fs::create_directories(p.parent_path(), ec);
        }

        Aur2Header header{};
        std::memcpy(header.magic, kAur2Magic, sizeof(header.magic));
        header.version = kAur2Version;
        header.kind = kind;
        header.uniqueId = m_effect ? static_cast<uint32_t>(m_effect->unique_id) : 0u;
        header.payloadSize = static_cast<uint32_t>(payload.size());

        // 原子写（2026-11-08 审计·预设中2）：与其余两格式统一口径。
        return preset_io::writeFileAtomic(
            filePath, [&header, &payload](std::ofstream& ofs) {
                ofs.write(reinterpret_cast<const char*>(&header),
                          sizeof(header));
                ofs.write(reinterpret_cast<const char*>(payload.data()),
                          static_cast<std::streamsize>(payload.size()));
                return ofs.good();
            });
    }

    bool loadPreset(const std::string& filePath) override {
        if (!m_loaded.load(std::memory_order_acquire) || !m_effect) return false;
        if (!m_pump || !m_pump->isReady()) return false;

        std::ifstream ifs(filePath, std::ios::binary);
        if (!ifs) return false;
        ifs.seekg(0, std::ios::end);
        const std::streamoff end = ifs.tellg();
        if (end <= 0 || end > 64LL * 1024 * 1024) return false;
        ifs.seekg(0, std::ios::beg);
        std::vector<uint8_t> file(static_cast<size_t>(end));
        ifs.read(reinterpret_cast<char*>(file.data()),
                 static_cast<std::streamsize>(file.size()));
        if (!ifs) return false;

        uint32_t kind = kAur2KindChunk;
        const uint8_t* payload = nullptr;
        size_t payloadSize = 0;
        // 文件声明的插件身份（AUR2 头 uniqueId / .fxp 的 fxID）；0 = 无
        // 从对账。装载前在泵线程内与当前插件对账（审计·预设中1）。
        uint32_t expectedPluginId = 0;
        // .fxp 的 FxCk 参数形态：无 count 前缀、float 大端序。
        bool paramsBigEndianNoCount = false;
        uint32_t fxpParamCount = 0;  // FxCk numParams@24 (0 = derive)

        if (file.size() >= sizeof(Aur2Header) &&
            std::memcmp(file.data(), kAur2Magic, 4) == 0) {
            Aur2Header header{};
            std::memcpy(&header, file.data(), sizeof(header));
            if (header.version > kAur2Version) return false;
            if (header.payloadSize > file.size() - sizeof(header)) return false;
            kind = header.kind;
            expectedPluginId = header.uniqueId;
            payload = file.data() + sizeof(header);
            payloadSize = header.payloadSize;
        } else if (file.size() >= 60 &&
                   std::memcmp(file.data(), "CcnK", 4) == 0) {
            // 标准 .fxp（vstfxstore.h 布局，字段全部大端）：
            //   'CcnK' | byteSize | fxMagic | version | fxID | fxVersion |
            //   numParams@24 | prgName[28]@28 | payload@56
            // fxMagic='FxCk' 为参数形态（payload = 大端 float 数组，
            // 个数 numParams）；'FPCh' 为 opaque chunk 形态
            // （payload = chunkSize@56 + chunk@60）。PLG-07：旧实现
            // 两者写反，真实 .fxp 恒被误解析。
            auto be32 = [&file](size_t off) -> uint32_t {
                return (static_cast<uint32_t>(file[off]) << 24) |
                       (static_cast<uint32_t>(file[off + 1]) << 16) |
                       (static_cast<uint32_t>(file[off + 2]) << 8) |
                       static_cast<uint32_t>(file[off + 3]);
            };
            const uint32_t fxMagic = be32(8);
            expectedPluginId = be32(16);
            if (fxMagic == 0x46504368u) {  // 'FPCh' chunk
                const uint32_t chunkSize = be32(56);
                if (chunkSize == 0 || chunkSize > file.size() - 60)
                    return false;
                kind = kAur2KindChunk;
                payload = file.data() + 60;
                payloadSize = chunkSize;
            } else if (fxMagic == 0x4678436Bu) {  // 'FxCk' params
                kind = kAur2KindParams;
                payload = file.data() + 56;
                payloadSize = file.size() - 56;
                paramsBigEndianNoCount = true;
                fxpParamCount = be32(24);
            } else {
                return false;
            }
        } else {
            return false;
        }

        bool ok = false;
        const bool ran = m_pump->postTaskAndWait(
            [&]() {
                if (!m_effect) return;
                for (auto& s : m_autoEdits) {
                    s.key.store(0, std::memory_order_release);
                }
                // 身份对账（审计·预设中1）：A 插件的预设不得装到 B 插件
                // 上。任一侧 id 为 0 表示无从对账，跳过（历史文件兼容）。
                if (expectedPluginId != 0 && m_effect->unique_id != 0 &&
                    expectedPluginId !=
                        static_cast<uint32_t>(m_effect->unique_id)) {
                    return;
                }
                if (kind == kAur2KindChunk) {
                    if (payloadSize == 0 || payloadSize > 0x7FFFFFFF) return;
                    ok = dispatch(VST_EFFECT_OPCODE_SET_CHUNK_DATA, 1,
                                  static_cast<intptr_t>(payloadSize),
                                  const_cast<uint8_t*>(payload)) != 0;
                    if (!ok) {
                        ok = dispatch(VST_EFFECT_OPCODE_SET_CHUNK_DATA, 0,
                                      static_cast<intptr_t>(payloadSize),
                                      const_cast<uint8_t*>(payload)) != 0;
                    }
                } else if (m_effect->set_parameter) {
                    // 参数形态两种：AUR2（count 前缀 + 原生端 float）与
                    // .fxp FxCk（无前缀、大端 float）。下标按目标插件
                    // num_params 夹取、值夹到 [0,1]、非有限数归零
                    // （审计·预设中1：旧实现只按文件长度夹取 count，
                    // 畸形文件可送越界下标与任意 float）。
                    uint32_t count = 0;
                    const uint8_t* floats = nullptr;
                    if (paramsBigEndianNoCount) {
                        count = static_cast<uint32_t>(payloadSize /
                                                      sizeof(float));
                        if (fxpParamCount > 0 && fxpParamCount < count)
                            count = fxpParamCount;
                        floats = payload;
                    } else if (payloadSize >= sizeof(uint32_t)) {
                        std::memcpy(&count, payload, sizeof(count));
                        const size_t maxCount =
                            (payloadSize - sizeof(uint32_t)) / sizeof(float);
                        count = std::min<uint32_t>(
                            count, static_cast<uint32_t>(maxCount));
                        floats = payload + sizeof(uint32_t);
                    }
                    if (floats) {
                        const int32_t np =
                            m_effect->num_params > 0 ? m_effect->num_params
                                                     : 0;
                        count = std::min<uint32_t>(
                            count, static_cast<uint32_t>(np));
                        for (uint32_t i = 0; i < count; ++i) {
                            float v = 0.0f;
                            if (paramsBigEndianNoCount) {
                                const uint8_t* b = floats + sizeof(float) * i;
                                const uint32_t bits =
                                    (static_cast<uint32_t>(b[0]) << 24) |
                                    (static_cast<uint32_t>(b[1]) << 16) |
                                    (static_cast<uint32_t>(b[2]) << 8) |
                                    static_cast<uint32_t>(b[3]);
                                std::memcpy(&v, &bits, sizeof(v));
                            } else {
                                std::memcpy(&v,
                                            floats + sizeof(float) * i,
                                            sizeof(v));
                            }
                            if (!std::isfinite(v)) v = 0.0f;
                            v = std::clamp(v, 0.0f, 1.0f);
                            safeCallSetParameter(m_effect->set_parameter,
                                                 m_effect, i, v);
                        }
                        ok = true;
                    }
                }
            },
            3000);
        if (!ran) {
            m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }
        return ok;
    }


private:
    bool fail(const std::string& message) {
        m_meta.isCompatible = false;
        m_meta.errorMessage = message;
        m_loaded.store(false, std::memory_order_release);
        return false;
    }

    void cleanupAfterFailedLoad() {
        if (m_effect && m_pump && m_pump->isReady() &&
            !m_threadAbandoned.load(std::memory_order_acquire)) {
            const bool done = m_pump->postTaskAndWait(
                [this]() {
                    if (m_effect) {
                        dispatch(VST_EFFECT_OPCODE_DESTROY);
                        m_effect = nullptr;
                    }
                },
                2000);
            if (!done) {
                // effClose 挂死：线程仍引用模块，绝不能 FreeLibrary。
                m_threadAbandoned.store(true, std::memory_order_release);
            }
        }
        if (m_module) {
            platform::module_mark_abandoned(m_module);
            platform::module_release(m_module);
        }
        if (!m_threadAbandoned.load(std::memory_order_acquire)) {
            m_pump.reset();
        }
        releaseDllDirs();
    }

    intptr_t dispatch(int32_t opcode, int32_t index = 0, intptr_t value = 0,
                      void* ptr = nullptr, float opt = 0.0f) {
        if (!m_effect || !m_effect->control) return 0;
        return safeCallDispatcher(m_effect, opcode, index, value, ptr, opt);
    }

    void ensureScratch(uint32_t frames) {
        if (frames == 0) frames = 1;
        if (m_monoScratch.size() < frames) m_monoScratch.resize(frames, 0.0f);
        if (m_zeroBuffer.size() < frames) m_zeroBuffer.assign(frames, 0.0f);
        if (m_discardBuffer.size() < frames) m_discardBuffer.assign(frames, 0.0f);
    }

    void copyThrough(float* const* inChannels, float* const* outChannels,
                     uint32_t numFrames, int channels) const {
        if (!outChannels) return;
        const float* monoIn = (inChannels && inChannels[0]) ? inChannels[0] : nullptr;
        for (int c = 0; c < channels; ++c) {
            if (!outChannels[c]) continue;
            const float* src = (inChannels && inChannels[c]) ? inChannels[c] : monoIn;
            if (src) {
                std::memcpy(outChannels[c], src, numFrames * sizeof(float));
            } else {
                std::memset(outChannels[c], 0, numFrames * sizeof(float));
            }
        }
    }

    bool readEffectString(int32_t opcode, std::string& out) {
        if (!m_effect) return false;
        char buf[512] = {};
        const intptr_t r = dispatch(opcode, 0, 0, buf);
        if (r == 0 && buf[0] == '\0') return false;
        // PLG-49: plugin may fill all 512 bytes without a NUL.
        out.assign(buf, strnlen(buf, sizeof(buf)));
        return !out.empty();
    }

    void fillMetadataFromEffect() {
        if (!m_effect) return;
        m_meta.format = PluginFormat::VST2;
        m_meta.isCompatible = true;
        m_meta.errorMessage.clear();
        m_meta.hasEditor = (m_effect->flags & VST_EFFECT_FLAG_EDITOR) != 0;

        std::string name;
        std::string product;
        std::string vendor;
        readEffectString(VST_EFFECT_OPCODE_NAME, name);
        readEffectString(VST_EFFECT_OPCODE_PRODUCT_NAME, product);
        if (!name.empty()) {
            m_meta.name = name;
        } else if (!product.empty()) {
            m_meta.name = product;
        } else {
            m_meta.name = m_meta.bundleName;
        }
        if (readEffectString(VST_EFFECT_OPCODE_VENDOR_NAME, vendor)) {
            m_meta.vendor = vendor;
        }
        if (m_meta.vendor.empty()) m_meta.vendor = "Unknown";
        m_meta.description = product;

        const int32_t version = static_cast<int32_t>(
            dispatch(VST_EFFECT_OPCODE_VENDOR_VERSION));
        m_meta.version = formatVst2Version(version > 0 ? version : m_effect->version);
        if (m_meta.version.empty()) m_meta.version = "1.0";

        const int32_t category = static_cast<int32_t>(dispatch(VST_EFFECT_OPCODE_CATEGORY));
        m_meta.category = categoryName(category);

        char idbuf[16] = {};
        std::snprintf(idbuf, sizeof(idbuf), "%08X",
                      static_cast<unsigned>(m_effect->unique_id));
        m_meta.id = idbuf;

        m_meta.latency =
            m_effect->delay > 0 ? static_cast<uint32_t>(m_effect->delay) : 0u;
        m_latency.store(m_meta.latency, std::memory_order_release);

        const int inCh = std::max(0, std::min(kMaxPluginChannels, static_cast<int>(m_effect->num_inputs)));
        const int outCh = std::max(0, std::min(kMaxPluginChannels, static_cast<int>(m_effect->num_outputs)));
        m_busIn.store(inCh, std::memory_order_relaxed);
        m_busOut.store(outCh, std::memory_order_relaxed);
        m_busInfo.inputBuses = inCh > 0 ? 1 : 0;
        m_busInfo.outputBuses = outCh > 0 ? 1 : 0;
        m_busInfo.mainInChannels = inCh;
        m_busInfo.mainOutChannels = outCh;

        if (outCh <= 0) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = "VST2 plugin has no audio outputs";
            return;
        }
    }

    bool showEditorOnPumpThread() {
        if (!m_effect || !m_effect->control) return false;
        // PLG-47: window died but state residue remains -- run the
        // old teardown before creating a second editor.
        if (m_editorOpen.load(std::memory_order_acquire) || m_editorHwnd) {
            if (m_editorHwnd && IsWindow(m_editorHwnd)) {
                ShowWindow(m_editorHwnd, SW_SHOW);
                FlashEditorToFront(m_editorHwnd);
                return true;
            }
            closeEditorOnPumpThread();
        }
        EnsureVst2WindowClassRegistered();

        vst_rect_t* rect = nullptr;
        dispatch(VST_EFFECT_OPCODE_EDITOR_GET_RECT, 0, 0, &rect);
        int width = rect ? static_cast<int>(rect->right - rect->left) : 0;
        int height = rect ? static_cast<int>(rect->bottom - rect->top) : 0;
        if (width < 100) width = 400;
        if (height < 80) height = 300;

        const std::wstring title =
            utf8ToWide(m_editorTitle.empty() ? m_meta.name : m_editorTitle);
        RECT rc = {0, 0, width, height};
        DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_THICKFRAME | WS_MAXIMIZEBOX;
        AdjustWindowRect(&rc, style, FALSE);

        HWND hwnd = CreateWindowExW(0, L"AuraDSP_VST2_Host_Window", title.c_str(), style,
                                    CW_USEDEFAULT, CW_USEDEFAULT, rc.right - rc.left,
                                    rc.bottom - rc.top, NULL, NULL, GetModuleHandleW(NULL),
                                    NULL);
        if (!hwnd) return false;

        m_editorHwnd = hwnd;
        m_editorOpen.store(true, std::memory_order_release);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
        m_pump->registerEditor(hwnd);

        const intptr_t opened = dispatch(VST_EFFECT_OPCODE_EDITOR_OPEN, 0, 0,
                                         reinterpret_cast<void*>(hwnd));
        if (!IsWindow(hwnd) ||
            (opened == 0 && !GetWindow(hwnd, GW_CHILD))) {
            // PLG-47: EDITOR_OPEN failed and no child appeared --
            // do not mark a dead editor as open.
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
            if (m_pump) m_pump->unregisterEditor(hwnd);
            if (IsWindow(hwnd)) DestroyWindow(hwnd);
            m_editorHwnd = nullptr;
            m_editorOpen.store(false, std::memory_order_release);
            return false;
        }

        // 打开后二次核验尺寸（DPI 缩放与异步排版修正）
        vst_rect_t* postRect = nullptr;
        dispatch(VST_EFFECT_OPCODE_EDITOR_GET_RECT, 0, 0, &postRect);
        if (postRect) {
            int postWidth = static_cast<int>(postRect->right - postRect->left);
            int postHeight = static_cast<int>(postRect->bottom - postRect->top);
            if (postWidth > 100 && postHeight > 80 && (postWidth != width || postHeight != height)) {
                width = postWidth;
                height = postHeight;
                RECT postRc = {0, 0, width, height};
                AdjustWindowRect(&postRc, style, FALSE);
                SetWindowPos(hwnd, NULL, 0, 0, postRc.right - postRc.left, postRc.bottom - postRc.top,
                             SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
                ResizeDirectChildren(hwnd);
            }
        }

        resetSettleTicks();
        SetTimer(hwnd, kSizeSettleTimerId, 100, nullptr);
        SetTimer(hwnd, kEditorIdleTimerId, 30, nullptr);
        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);
        FlashEditorToFront(hwnd);
        return true;
    }

    void onEditorResize() override {
        if (m_editorHwnd && IsWindow(m_editorHwnd)) {
            ResizeDirectChildren(m_editorHwnd);
        }
    }

    void pollEditorSize() override {
        if (!m_effect || !m_editorHwnd || !IsWindow(m_editorHwnd)) return;
        vst_rect_t* rect = nullptr;
        dispatch(VST_EFFECT_OPCODE_EDITOR_GET_RECT, 0, 0, &rect);
        if (!rect) return;
        int rw = static_cast<int>(rect->right - rect->left);
        int rh = static_cast<int>(rect->bottom - rect->top);
        if (rw <= 50 || rh <= 50) return;
        RECT clientRc = {};
        GetClientRect(m_editorHwnd, &clientRc);
        int curW = clientRc.right - clientRc.left;
        int curH = clientRc.bottom - clientRc.top;
        if (std::abs(curW - rw) > 2 || std::abs(curH - rh) > 2) {
            DWORD style = static_cast<DWORD>(GetWindowLongPtrW(m_editorHwnd, GWL_STYLE));
            RECT r = {0, 0, rw, rh};
            AdjustWindowRect(&r, style, FALSE);
            SetWindowPos(m_editorHwnd, NULL, 0, 0, r.right - r.left, r.bottom - r.top,
                         SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
            ResizeDirectChildren(m_editorHwnd);
        }
    }

    void closeEditorOnPumpThread() {
        HWND hwnd = m_editorHwnd;
        if (hwnd) {
            KillTimer(hwnd, kSizeSettleTimerId);
            KillTimer(hwnd, kEditorIdleTimerId);
            if (editorQuarantineMatch(m_meta.name, m_meta.path)) {
                AURADSP_WARN("[DBG VST2 closeEditor] quarantine: 插件自身 teardown 缺陷，跳过 effEditClose");
            } else {
                if (m_effect) dispatch(VST_EFFECT_OPCODE_EDITOR_CLOSE);
            }
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
            if (m_pump) m_pump->unregisterEditor(hwnd);
            if (IsWindow(hwnd)) DestroyWindow(hwnd);
        }
        m_editorHwnd = nullptr;
        m_editorOpen.store(false, std::memory_order_release);
    }

    void updateTimeInfo() {
        const double sr = m_sampleRate > 0 ? m_sampleRate : 48000.0;
        // PLG-77（2026-12-28）：自由运行宿主只给连续采样/秒时间轴与
        // 固定 120/4-4 事实；音乐位置（ppq）与小节位置不再声明有效。
        m_timeInfo.samplePos = transport::Vst2SamplePos(m_continuousSamples);
        m_timeInfo.sampleRate = sr;
        m_timeInfo.nanoSeconds =
            transport::Vst2NanoSeconds(m_continuousSamples, sr);
        m_timeInfo.ppqPos = 0.0;
        m_timeInfo.tempo = 120.0;
        m_timeInfo.barStartPos = 0.0;
        m_timeInfo.cycleStartPos = 0.0;
        m_timeInfo.cycleEndPos = 0.0;
        m_timeInfo.timeSigNumerator = 4;
        m_timeInfo.timeSigDenominator = 4;
        m_timeInfo.smpteOffset = 0;
        m_timeInfo.smpteFrameRate = 1;
        m_timeInfo.samplesToNextClock = 0;
        m_timeInfo.flags = transport::kVst2Flags;
    }

    intptr_t handleHostCallback(int32_t opcode, int32_t index, intptr_t value, void* ptr,
                                float opt) {
        switch (opcode) {
            case VST_HOST_OPCODE_AUTOMATE: /* audioMasterAutomate */
                if (m_effect && index >= 0 && index < m_effect->num_params) {
                    const float v = std::isfinite(opt)
                                        ? std::clamp(opt, 0.0f, 1.0f)
                                        : 0.0f;
                    pluginParamSyncBroadcast(this, static_cast<uint32_t>(index),
                                             static_cast<double>(v));
                    return VST_STATUS_TRUE;
                }
                return 0;
            case VST_HOST_OPCODE_VST_VERSION: /* 1 */
                return 2400;
            case 2: /* audioMasterCurrentId */
                return m_effect ? static_cast<intptr_t>(m_effect->unique_id) : 0;
            case 3: /* audioMasterIdle */
                return 1;
            case 7: /* audioMasterGetTime */
                updateTimeInfo();
                return reinterpret_cast<intptr_t>(&m_timeInfo);
            case VST_HOST_OPCODE_EVENT: /* 9 */
                return 1;
            case VST_HOST_OPCODE_IO_MODIFIED: { /* 13 */
                if (m_effect) {
                    m_latency.store(m_effect->delay > 0
                                        ? static_cast<uint32_t>(m_effect->delay)
                                        : 0u,
                                    std::memory_order_release);
                }
                return VST_STATUS_TRUE;
            }
            case VST_HOST_OPCODE_EDITOR_RESIZE: /* 15 */ {
                int newW = static_cast<int>(index);
                int newH = static_cast<int>(value);
                if (newW > 50 && newH > 50 && m_editorHwnd && IsWindow(m_editorHwnd)) {
                    DWORD style = static_cast<DWORD>(GetWindowLongPtrW(m_editorHwnd, GWL_STYLE));
                    RECT r = {0, 0, newW, newH};
                    AdjustWindowRect(&r, style, FALSE);
                    SetWindowPos(m_editorHwnd, NULL, 0, 0, r.right - r.left, r.bottom - r.top,
                                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
                    ResizeDirectChildren(m_editorHwnd);
                }
                return VST_STATUS_TRUE;
            }
            case VST_HOST_OPCODE_GET_SAMPLE_RATE: /* 16 */
                return static_cast<intptr_t>(m_sampleRate > 0 ? m_sampleRate : 48000.0);
            case VST_HOST_OPCODE_GET_BLOCK_SIZE: /* 17 */
                return static_cast<intptr_t>(m_maxBlockSize > 0 ? m_maxBlockSize : 1024);
            case 18: /* audioMasterGetInputLatency */
                return 0;
            case 19: /* audioMasterGetOutputLatency */
                return 0;
            case VST_HOST_OPCODE_GET_ACTIVE_THREAD: /* 23 */
                return m_inProcess.load(std::memory_order_relaxed)
                           ? 2 /* kVstProcessLevelRealtime */
                           : 1 /* kVstProcessLevelUser */;
            case 24: /* audioMasterGetAutomationState */
                return 1; /* kVstAutomationRead */
            case VST_HOST_OPCODE_VENDOR_NAME: /* 32 */
                copyHostString(ptr, value, "AuraDSP");
                return VST_STATUS_TRUE;
            case VST_HOST_OPCODE_PRODUCT_NAME: /* 33 */
                copyHostString(ptr, value, "AuraDSP Host");
                return VST_STATUS_TRUE;
            case VST_HOST_OPCODE_VENDOR_VERSION: /* 34 */
                return 2400;
            case 35: /* audioMasterVendorSpecific */
                return 0;
            case VST_HOST_OPCODE_SUPPORTS: { /* 37 */
                if (!ptr) return VST_STATUS_FALSE;
                const char* canDo = static_cast<const char*>(ptr);
                // PLG-45: only claim what process()/lifecycle really
                // do -- no event/MIDI delivery, no IO-change rebuild,
                // no shell hosting.
                if (std::strcmp(canDo, "sizeWindow") == 0 ||
                    std::strcmp(canDo, "sendVstTimeInfo") == 0 ||
                    std::strcmp(canDo, "startStopProcess") == 0 ||
                    std::strcmp(canDo, "supplyIdle") == 0) {
                    return VST_STATUS_TRUE;
                }
                return VST_STATUS_FALSE;
            }
            case VST_HOST_OPCODE_LANGUAGE: /* 38 */
                return 1; /* kVstLangEnglish */
            case VST_HOST_OPCODE_GET_EFFECT_DIRECTORY: /* 41 */
                // Steinberg 官方规范：返回值是 char* 目录字符串指针！
                // 传了 buffer 则安全拷贝，返回指向内部目录字符串的指针
                if (ptr) {
                    copyHostString(ptr, value, m_pluginDir.c_str());
                }
                return reinterpret_cast<intptr_t>(m_pluginDir.c_str());
            case 42: /* audioMasterUpdateDisplay */
                return VST_STATUS_TRUE;
            case 43: /* audioMasterBeginEdit */
                return VST_STATUS_TRUE;
            case 44: /* audioMasterEndEdit */
                return VST_STATUS_TRUE;
            case 45: /* audioMasterOpenFileSelector */
            case 46: /* audioMasterCloseFileSelector */
                return 0;
            default:
                return 0;
        }
    }

    static intptr_t VST_FUNCTION_INTERFACE hostCallback(vst_effect_t* effect, int32_t opcode,
                                                        int32_t index, intptr_t value,
                                                        void* ptr, float opt) {
        Vst2Instance* self = nullptr;
        // PLG-45: only trust the reserved field on a well-formed
        // AEffect (magic checked); a plugin that left it uninitialised
        // must not hand us a wild pointer.
        if (effect && effect->magic_number == static_cast<int32_t>(VST_MAGICNUMBER) &&
            effect->_unknown_00) {
            self = static_cast<Vst2Instance*>(effect->_unknown_00);
        }
        if (!self) self = g_constructing;
        if (!self) return 0;
        return self->handleHostCallback(opcode, index, value, ptr, opt);
    }

    vst_effect_t* m_effect = nullptr;
    platform::ModuleLoadToken m_module;
    std::shared_ptr<ModulePumpThread> m_pump;
    std::string m_moduleKey;
    PluginMetadata m_meta;
    PluginBusInfo m_busInfo;
    std::string m_pluginDir;
    HWND m_editorHwnd = nullptr;
    std::string m_editorTitle;

    std::atomic<bool> m_loaded{false};
    std::atomic<bool> m_active{false};
    std::atomic<bool> m_bypassed{false};
    std::atomic<bool> m_editorOpen{false};
    std::atomic<bool> m_threadAbandoned{false};
    std::atomic<bool> m_inProcess{false};
    std::atomic<uint32_t> m_latency{0};
    std::atomic<int> m_channelHint{2};
    std::atomic<int> m_busIn{0};
    std::atomic<int> m_busOut{0};

    double m_sampleRate = 48000.0;
    uint32_t m_maxBlockSize = 1024;
    int64_t m_continuousSamples = 0;
    std::vector<float> m_monoScratch;
    std::vector<float> m_zeroBuffer;
    std::vector<float> m_discardBuffer;
    Vst2TimeInfo m_timeInfo{};
};

} // namespace

std::unique_ptr<IPluginInstance> createVst2Instance() {
    return std::make_unique<Vst2Instance>();
}

} // namespace auradsp
