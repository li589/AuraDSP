#include "plugin_host.h"
#include "auradsp_engine.h"
#include "clap_metadata.h"
#include "debug_log.h"
#include "module_entry_session.h"
#include "module_pump.h"
#include "platform/port/module.h"
#include "plugin_bundle.h"
#include "plugin_metadata_util.h"
#include "plugins/plugin_limits.h"
#include "plugins/formats/transport_clock.h"
#include "plugins/preset_io.h"
#include "win32_util.h"

#include <clap/clap.h>
#if defined(_WIN32)
#include <windows.h>
#endif  // 非 Windows：Win32 类型/惰性 API 由 platform/posix 兼容层提供（二期阶段一）

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstring>
#include <exception>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace fs = std::filesystem;

namespace auradsp {
static uint32_t CLAP_ABI emptyInEventsSize(const clap_input_events_t*) { return 0; }
static const clap_event_header_t* CLAP_ABI emptyInEventsGet(const clap_input_events_t*, uint32_t) { return nullptr; }
static bool CLAP_ABI emptyOutEventsTryPush(const clap_output_events_t*, const clap_event_header_t*) { return true; }

class ClapPluginInstance : public IPluginInstance {
public:
    ClapPluginInstance() = default;
    ~ClapPluginInstance() override {
        // 兜底卸载（load 失败等提前析构路径）。unload 内部已释放共享泵引用
        // （C1：最后一实例时 PumpDeleter 负责停线程），故此处无需再停。
        unload();
    }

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
        acquireDllDirs(path);

        m_meta = PluginMetadata{};
        /* 快扫种子是文件头启发式，不进加载路（压过描述符即假数据）；
         * 深扫种子维持 B1「种子为准」。 */
        if (scanSeed && !scanSeed->fromQuickScan) seedMetadataFromScan(m_meta, *scanSeed);
        m_meta.path = path;
        m_meta.format = PluginFormat::CLAP;

        std::string arch;
        std::string binaryPath = resolvePluginBundleBinary(path, ".clap", &arch);
        if (binaryPath.empty()) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = "Invalid CLAP bundle or binary path";
            return false;
        }
        std::wstring wpath = utf8ToWide(binaryPath);
        // 位数判定与架构匹配（支持 64 位与 32 位双宿主）：
        // 本进程按 sizeof(void*) 确定自身架构（64 位或 32 位位桥）。
        // 目标二进制通过 pluginBinaryBitness 判定（PE/ELF 头解析）。
        const int hostBitness = (sizeof(void*) == 8) ? 64 : 32;
        const int binBitness = pluginBinaryBitness(wpath);
        const PluginBinaryArch binArch = pluginBinaryArch(wpath);
        m_meta.is64Bit = (binBitness == 64);
        m_meta.binaryArch = pluginBinaryArchName(binArch);
        if (binBitness != 0 && binBitness != hostBitness) {
            m_meta.isCompatible = false;
            if (hostBitness == 64) {
                m_meta.errorMessage = "32 位插件无法在 64 位宿主加载：请使用 32 位位桥宿主";
            } else {
                m_meta.errorMessage = "64 位插件无法在 32 位位桥宿主加载";
            }
            return false;
        }
        if (binArch != PluginBinaryArch::Unknown && binArch != hostNativeArch()) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = std::string(pluginBinaryArchName(binArch)) +
                " 插件无法在 " + hostNativeArchName() + " 宿主加载";
            return false;
        }
        m_module = platform::module_open_utf8(binaryPath.c_str());
        if (!m_module) {
            m_meta.isCompatible = false;
            const char* err = platform::module_last_error_text();
            m_meta.errorMessage = "Failed to load CLAP library: " +
                std::string(err && *err ? err : "unknown error");
            return false;
        }

        m_entry = reinterpret_cast<const clap_plugin_entry_t*>(
            platform::module_symbol(m_module, "clap_entry"));
        if (!m_entry) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = "Missing 'clap_entry' symbol in CLAP binary";
            platform::module_close(m_module);
            m_module = nullptr;
            return false;
        }

        // B3-②（2026-10-12）：entry->init 及其后的插件实例化全部移入 CLAP
        // plugin main 线程。JUCE 系插件的 MessageManager 在 entry->init 首次
        // 触达并把 message thread 固定为"首触线程"——旧结构里那是 caller
        // （音频 isolate，不能泵消息），后续一切 GUI 调用因此死等或产出
        // 无泵子窗口（白框）。该线程同时承担本插件的 GUI 消息泵与全部
        // main-thread 任务，与 VST3 侧"attached 全在编辑器线程"的成功拓扑同构。
        //
        // C1（2026-10-12）：泵线程改为按模块共享（ModulePumpThread）——同一
        // DLL 被多槽挂载时 LoadLibrary 返回同一模块，两实例若各建一条线程，
        // JUCE MessageManager 归属互斥 → 死锁。此处按规范化二进制路径取得
        // （必要时新建）共享泵；引用计数归零（最后一实例卸载）时线程才停。
        m_moduleKey = normalizeModuleKey(wpath);
        m_pump = ModulePumpThread::acquire(m_moduleKey);
        if (!m_pump || !m_pump->isReady()) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = "CLAP main thread failed to start";
            m_pump.reset();
            platform::module_close(m_module);
            m_module = nullptr;
            m_entry = nullptr;
            return false;
        }

        std::string initErr;
        bool taskRan = m_pump->postTaskAndWait([&]() {
            if (!acquireEntrySession(path, initErr)) {
                return;
            }

            if (!m_entry->get_factory) {
                initErr = "clap_entry->get_factory is null";
                releaseEntrySession();
                m_entry = nullptr;
                return;
            }
            m_factory = reinterpret_cast<const clap_plugin_factory_t*>(
                m_entry->get_factory(CLAP_PLUGIN_FACTORY_ID));
            if (!m_factory || !m_factory->get_plugin_count ||
                !m_factory->get_plugin_descriptor ||
                !m_factory->create_plugin) {
                initErr = "Failed to retrieve CLAP_PLUGIN_FACTORY_ID";
                releaseEntrySession();
                m_entry = nullptr;
                return;
            }

            uint32_t count = m_factory->get_plugin_count(m_factory);
            if (count == 0) {
                initErr = "CLAP factory reports 0 plugins";
                releaseEntrySession();
                m_entry = nullptr;
                return;
            }

            const clap_plugin_descriptor_t* targetDesc = nullptr;
            for (uint32_t i = 0; i < count; ++i) {
                const clap_plugin_descriptor_t* d = m_factory->get_plugin_descriptor(m_factory, i);
                if (!d || !d->id) continue;  // PLG-08/49 null id guard
                if (pluginId.empty() || pluginId == d->id) {
                    targetDesc = d;
                    break;
                }
            }

            if (!targetDesc) {
                // PLG-08: a specified pluginId that matches nothing
                // must fail -- silently loading descriptor 0 loads
                // the wrong plugin (session restore without scan).
                initErr = pluginId.empty()
                              ? "CLAP factory has no usable descriptor"
                              : "CLAP plugin id not found: " + pluginId;
                releaseEntrySession();
                m_entry = nullptr;
                return;
            }

            if (targetDesc) {
                // 与扫描路共用同一填充实现；scanSeed 已填的字段不会被覆盖。
                applyClapDescriptor(m_meta, targetDesc, wpath, path);
            }

            initHostStruct();
            // Create by the descriptor's own id, not the (possibly
            // seeded) meta id.
            m_plugin = m_factory->create_plugin(m_factory, &m_host, targetDesc->id);
            if (!m_plugin) {
                initErr = "factory->create_plugin() returned null for ID: " + m_meta.id;
                releaseEntrySession();
                m_entry = nullptr;
                return;
            }

            if (!m_plugin->init || !m_plugin->init(m_plugin)) {
                initErr = "plugin->init() failed";
                m_plugin->destroy(m_plugin);
                m_plugin = nullptr;
                releaseEntrySession();
                m_entry = nullptr;
                return;
            }

            auto gui = reinterpret_cast<const clap_plugin_gui_t*>(
                m_plugin->get_extension(m_plugin, CLAP_EXT_GUI));
            m_meta.hasEditor = (gui != nullptr);
        }, 10000);
        if (!taskRan || !initErr.empty()) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = taskRan ? initErr : "CLAP main thread task timeout during load";
            if (!taskRan) {
                // 泵线程挂死于 init —— 隔离（放弃释放）而非 detach 后继续用本
                // 对象：登记废弃，由 manager 把整个实例移入静态隔离区。
                // m_pump 引用保留（不 reset）——挂死线程可能仍引用泵对象。
                m_threadAbandoned.store(true, std::memory_order_release);
                return false;
            }
            // init 正常返回错误：线程健康，先释放共享泵引用（可能顺带停线程），
            // 再卸载模块。与 VST3 侧失败路径对齐（B3 时 CLAP 漏了停线程）。
            m_pump.reset();
            platform::module_close(m_module);
            m_module = nullptr;
            return false;
        }

        m_isLoaded = true;
        m_meta.isCompatible = true;
        return true;
    }

    // 模块级入口会话（见 module_entry_session.h 的定罪记录）：entry 的
    // init/deinit 是模块装载级调用——首个存活实例 init、最后一个实例
    // deinit，绝不能按实例配对（deinit 会把工厂永久作废，同模块后续
    // 加载全部失败）。两函数都在泵线程调用（load 任务 / unload 销毁
    // 任务内），与插件代码的线程亲和一致。
    bool acquireEntrySession(const std::string& path, std::string& err) {
        auto session = moduleEntrySessions().acquire(
            m_moduleKey, static_cast<const void*>(m_entry));
        std::lock_guard<std::mutex> lock(session->mutex);
        if (!session->initialized) {
            if (!m_entry->init(path.c_str())) {
                err = "clap_entry->init() returned false";
                return false;
            }
            session->initialized = true;
        }
        session->refs += 1;
        m_entrySession = std::move(session);
        m_entrySessionHeld = true;
        return true;
    }

    void releaseEntrySession() {
        if (!m_entrySessionHeld) return;
        m_entrySessionHeld = false;
        auto session = std::move(m_entrySession);
        std::lock_guard<std::mutex> lock(session->mutex);
        session->refs -= 1;
        if (session->refs == 0 && session->initialized) {
            if (m_entry) m_entry->deinit();
            session->initialized = false;
        }
    }

    void unload() override {
        // abandoned 守卫必须最先执行：泵线程挂死后仍卡在插件代码里，此处的
        // destroy/FreeLibrary 都会撞上它（卸载正在执行的 DLL = 0xC0000374）。
        // 整体跳过销毁，manager 据 abandoned() 把实例移入静态隔离区。
        if (m_threadAbandoned.load(std::memory_order_acquire)) {
            AURADSP_WARN("[DBG CLAP unload] WARNING: pump abandoned; skipping all teardown (quarantine)");
            m_isLoaded = false;
            return;
        }
        if (m_isLoaded) {
            AURADSP_DBG("[DBG CLAP unload] step 1: closeEditor");
            closeEditor();
            AURADSP_DBG("[DBG CLAP unload] step 2: deactivate");
            deactivate();
            // plugin->destroy + entry->deinit 移入 plugin main 线程（JUCE
            // message thread 所在线程；10-12 曾实证跨线程 destroy 死锁）。
            AURADSP_DBG("[DBG CLAP unload] step 3: destroy on clap main thread");
            bool destroyed = m_pump->postTaskAndWait([&]() {
                if (m_plugin) {
                    m_plugin->destroy(m_plugin);
                    m_plugin = nullptr;
                }
                releaseEntrySession();
                m_entry = nullptr;
            }, 3000);
            if (!destroyed) {
                AURADSP_WARN("[DBG CLAP unload] WARNING: main thread unresponsive; quarantining instance");
                m_threadAbandoned.store(true, std::memory_order_release);
                return;   // manager 据此把实例移入静态隔离区（泄漏而非 UAF）
            }
            AURADSP_DBG("[DBG CLAP unload] step 3 done");
            m_isLoaded = false;
        }
        // C1：释放共享泵引用。若本实例是该模块最后一持有者，PumpDeleter 在此
        // 停线程（join 有界 3s，挂死则泄漏泵对象）；否则线程继续服务其他槽位
        // 的同插件实例。必须在 FreeLibrary 之前——确保卸载 DLL 时其中代码
        // 已无人执行。
        m_pump.reset();
        if (m_module) {
            AURADSP_DBG("[DBG CLAP unload] step 5: FreeLibrary");
            platform::module_close(m_module);
            AURADSP_DBG("[DBG CLAP unload] step 5 done");
            m_module = nullptr;
        }
        // F1：回收本插件登记过的 DLL 搜索目录（AddDllDirectory 的 cookie）。
        // 在 FreeLibrary 之后执行：目录只影响后续 LoadLibrary 解析。
        releaseDllDirs();
        m_isLoaded = false;
        AURADSP_DBG("[DBG CLAP unload] complete");
    }

    bool activate(double sampleRate, uint32_t maxBlockSize) override {
        // PLG-39: lifecycle on pump (plugin main) thread.
        if (m_pump && m_pump->isReady() && !m_pump->isPumpThread()) {
            bool ok = false;
            bool ran = m_pump->postTaskAndWait(
                [&]() { ok = activateImpl(sampleRate, maxBlockSize); }, 10000);
            if (!ran) m_threadAbandoned.store(true, std::memory_order_release);
            return ran && ok;
        }
        return activateImpl(sampleRate, maxBlockSize);
    }

    bool activateImpl(double sampleRate, uint32_t maxBlockSize) {
        if (!m_isLoaded || !m_plugin) return false;
        if (m_isActive.load(std::memory_order_acquire)) deactivate();

        m_sampleRate = sampleRate;
        m_maxBlockSize = maxBlockSize;

        m_numInputPorts = 0;
        m_numOutputPorts = 0;
        m_inPortChannels.clear();
        m_outPortChannels.clear();
        m_inBufs.clear();
        m_outBufs.clear();
        m_auxInBuffers.clear();
        m_auxInPtrs.clear();
        m_auxOutBuffers.clear();
        m_auxOutPtrs.clear();

        const auto* ports = reinterpret_cast<const clap_plugin_audio_ports_t*>(
            m_plugin->get_extension(m_plugin, CLAP_EXT_AUDIO_PORTS));
        m_mainInPort = 0;
        m_mainOutPort = 0;
        if (ports && ports->count && ports->get) {
            m_numInputPorts = std::min<uint32_t>(ports->count(m_plugin, true), 32u);
            m_numOutputPorts = std::min<uint32_t>(ports->count(m_plugin, false), 32u);
            m_inPortChannels.assign(m_numInputPorts, 0);
            m_outPortChannels.assign(m_numOutputPorts, 0);
            for (uint32_t i = 0; i < m_numInputPorts; ++i) {
                clap_audio_port_info_t info = {};
                if (ports->get(m_plugin, i, true, &info)) {
                    m_inPortChannels[i] = info.channel_count;
                    if (info.flags & CLAP_AUDIO_PORT_IS_MAIN) m_mainInPort = i;
                }
            }
            for (uint32_t i = 0; i < m_numOutputPorts; ++i) {
                clap_audio_port_info_t info = {};
                if (ports->get(m_plugin, i, false, &info)) {
                    m_outPortChannels[i] = info.channel_count;
                    if (info.flags & CLAP_AUDIO_PORT_IS_MAIN) m_mainOutPort = i;
                }
            }
        } else {
            m_numInputPorts = 1;
            m_numOutputPorts = 1;
            m_inPortChannels.assign(1, 2);
            m_outPortChannels.assign(1, 2);
        }

        m_inChannels = m_numInputPorts > 0
                           ? std::clamp<uint32_t>(m_inPortChannels[m_mainInPort], 1u, 8u)
                           : 0;
        m_outChannels = m_numOutputPorts > 0
                            ? std::clamp<uint32_t>(m_outPortChannels[m_mainOutPort], 1u, 8u)
                            : 0;

        m_inBufs.assign(m_numInputPorts, clap_audio_buffer_t{});
        m_outBufs.assign(m_numOutputPorts, clap_audio_buffer_t{});
        m_auxInBuffers.assign(m_numInputPorts, {});
        m_auxInPtrs.assign(m_numInputPorts, {});
        m_auxOutBuffers.assign(m_numOutputPorts, {});
        m_auxOutPtrs.assign(m_numOutputPorts, {});
        for (uint32_t i = 0; i < m_numInputPorts; ++i) {
            if (i == m_mainInPort) continue;
            const uint32_t ch = std::min<uint32_t>(m_inPortChannels[i], 16u);
            if (ch == 0) continue;
            m_auxInBuffers[i].assign(ch, std::vector<float>(maxBlockSize, 0.0f));
            m_auxInPtrs[i].resize(ch);
            for (uint32_t c = 0; c < ch; ++c) m_auxInPtrs[i][c] = m_auxInBuffers[i][c].data();
        }
        for (uint32_t i = 0; i < m_numOutputPorts; ++i) {
            if (i == m_mainOutPort) continue;
            const uint32_t ch = std::min<uint32_t>(m_outPortChannels[i], 16u);
            if (ch == 0) continue;
            m_auxOutBuffers[i].assign(ch, std::vector<float>(maxBlockSize, 0.0f));
            m_auxOutPtrs[i].resize(ch);
            for (uint32_t c = 0; c < ch; ++c) m_auxOutPtrs[i][c] = m_auxOutBuffers[i][c].data();
        }

        m_busInfo = PluginBusInfo{};
        m_busInfo.inputBuses = static_cast<int>(m_numInputPorts);
        m_busInfo.outputBuses = static_cast<int>(m_numOutputPorts);
        m_busInfo.mainInChannels = static_cast<int>(m_inChannels);
        m_busInfo.mainOutChannels = static_cast<int>(m_outChannels);
        for (uint32_t i = 0; i < m_numInputPorts; ++i) {
            if (i != m_mainInPort && m_inPortChannels[i] > 0) ++m_busInfo.auxInputBuses;
        }
        for (uint32_t i = 0; i < m_numOutputPorts; ++i) {
            if (i != m_mainOutPort && m_outPortChannels[i] > 0) ++m_busInfo.auxOutputBuses;
        }

        if (!m_plugin->activate ||
            !m_plugin->activate(m_plugin, sampleRate, 1, maxBlockSize)) {
            return false;
        }

        if (m_plugin->start_processing && !m_plugin->start_processing(m_plugin)) {
            if (m_plugin->deactivate) m_plugin->deactivate(m_plugin);
            return false;
        }

        // Query latency
        auto latExt = reinterpret_cast<const clap_plugin_latency_t*>(
            m_plugin->get_extension(m_plugin, CLAP_EXT_LATENCY));
        if (latExt && latExt->get) {
            m_meta.latency = latExt->get(m_plugin);
        } else {
            m_meta.latency = 0;
        }

        m_isActive.store(true, std::memory_order_release);
        m_lifecycleBypassed.store(false, std::memory_order_release);
        return true;
    }

    void deactivate() override {
        if (m_pump && m_pump->isReady() && !m_pump->isPumpThread() &&
            m_isActive.load(std::memory_order_acquire)) {
            bool ran = m_pump->postTaskAndWait(
                [this]() { deactivateImpl(); }, 10000);
            if (!ran) m_threadAbandoned.store(true, std::memory_order_release);
            return;
        }
        deactivateImpl();
    }

    void deactivateImpl() {
        if (m_isActive.load(std::memory_order_acquire) && m_plugin) {
            if (m_plugin->stop_processing) {
                m_plugin->stop_processing(m_plugin);
            }
            if (m_plugin->deactivate) m_plugin->deactivate(m_plugin);
            m_isActive.store(false, std::memory_order_release);
            m_lifecycleBypassed.store(true, std::memory_order_release);
        }
    }

    void process(float* const* inChannels, float* const* outChannels, uint32_t numFrames) override {
        t_pluginThreadRole = PluginThreadRole::Audio;
        m_audioThreadId.store(std::this_thread::get_id(), std::memory_order_relaxed);
        if (numFrames == 0) {
            t_pluginThreadRole = PluginThreadRole::Main;
            return;
        }
        if (!inChannels || !outChannels) {
            t_pluginThreadRole = PluginThreadRole::Main;
            return;
        }

        // 引擎链恒送立体声；主端口声道数在此裁剪，辅助端口按插件声明补偿。
        const int32_t inNc = static_cast<int32_t>(m_inChannels);
        const int32_t outNc = static_cast<int32_t>(m_outChannels);
        for (int32_t ch = 0; ch < inNc; ++ch) {
            if (!inChannels[ch]) {
                t_pluginThreadRole = PluginThreadRole::Main;
                return;
            }
        }
        for (int32_t ch = 0; ch < outNc; ++ch) {
            if (!outChannels[ch]) {
                t_pluginThreadRole = PluginThreadRole::Main;
                return;
            }
        }

        // F-2：请求态（m_bypassed，控制线程写）与已应用态
        // （m_lifecycleBypassed，泵线程切完生命周期后发布）不一致 =
        // 切换在途 → 本块直通，绝不在插件停态时调其 process()。
        if (!m_isActive.load(std::memory_order_acquire) || !m_plugin ||
            m_bypassed.load(std::memory_order_acquire) ||
            m_lifecycleBypassed.load(std::memory_order_acquire)) {
            if (inChannels != outChannels) {
                const int32_t copyChannels = (std::min)(inNc, outNc);
                for (int32_t ch = 0; ch < copyChannels; ++ch) {
                    std::memcpy(outChannels[ch], inChannels[ch],
                                numFrames * sizeof(float));
                }
            }
            t_pluginThreadRole = PluginThreadRole::Main;
            return;
        }

        for (uint32_t p = 0; p < m_numInputPorts; ++p) {
            clap_audio_buffer_t& buf = m_inBufs[p];
            buf = {};
            if (p == m_mainInPort) {
                buf.data32 = (float**)inChannels;
                buf.channel_count = m_inChannels;
            } else if (!m_auxInPtrs[p].empty()) {
                for (auto& chBuf : m_auxInBuffers[p]) {
                    std::fill_n(chBuf.begin(),
                                std::min<size_t>(numFrames, chBuf.size()), 0.0f);
                }
                buf.data32 = m_auxInPtrs[p].data();
                buf.channel_count = static_cast<uint32_t>(m_auxInPtrs[p].size());
            }
        }
        for (uint32_t p = 0; p < m_numOutputPorts; ++p) {
            clap_audio_buffer_t& buf = m_outBufs[p];
            buf = {};
            if (p == m_mainOutPort) {
                buf.data32 = (float**)outChannels;
                buf.channel_count = m_outChannels;
            } else if (!m_auxOutPtrs[p].empty()) {
                buf.data32 = m_auxOutPtrs[p].data();
                buf.channel_count = static_cast<uint32_t>(m_auxOutPtrs[p].size());
            }
        }

        static_assert(
            transport::kClapIsPlaying == CLAP_TRANSPORT_IS_PLAYING &&
            transport::kClapHasTempo == CLAP_TRANSPORT_HAS_TEMPO &&
            transport::kClapHasTimeSignature == CLAP_TRANSPORT_HAS_TIME_SIGNATURE &&
            transport::kClapHasSecondsTimeline == CLAP_TRANSPORT_HAS_SECONDS_TIMELINE,
            "transport_clock CLAP flags drifted from SDK");
        clap_event_transport_t transport = {};
        transport.header.size = sizeof(transport);
        transport.header.type = CLAP_EVENT_TRANSPORT;
        transport.header.time = 0;
        // PLG-77（2026-12-28）：自由运行宿主只声明播放/固定 120-4/4
        // 与秒时间轴；不置 HAS_BEATS_TIMELINE（无音乐拍点位置）。
        transport.flags = transport::kClapFlags;
        transport.song_pos_seconds = transport::ClapSecondsFromSamples(
            m_continuousSamples, m_sampleRate);
        transport.tempo = 120.0;
        transport.tsig_num = 4;
        transport.tsig_denom = 4;

        clap_input_events_t emptyIn = { nullptr, emptyInEventsSize, emptyInEventsGet };
        clap_output_events_t emptyOut = { nullptr, emptyOutEventsTryPush };

        clap_process_t proc = {};
        proc.steady_time = transport::SteadyTime(m_continuousSamples);
        proc.frames_count = numFrames;
        proc.transport = &transport;
        proc.audio_inputs = m_inBufs.empty() ? nullptr : m_inBufs.data();
        proc.audio_inputs_count = m_numInputPorts;
        proc.audio_outputs = m_outBufs.empty() ? nullptr : m_outBufs.data();
        proc.audio_outputs_count = m_numOutputPorts;
        proc.in_events = &emptyIn;
        proc.out_events = &emptyOut;

        m_inPluginProcess.store(true, std::memory_order_release);
        clap_process_status status = m_plugin->process(m_plugin, &proc);
        m_inPluginProcess.store(false, std::memory_order_release);
        m_continuousSamples += static_cast<int64_t>(numFrames);
        if (status == CLAP_PROCESS_ERROR) {
            // Bypass on error：只写请求态。生命周期切换绝不在音频线程做
            // （F-2）——用户下次切换旁路时由泵线程补齐，期间本槽直通。
            m_bypassed.store(true, std::memory_order_release);
        }
        if (m_outChannels == 1 && m_channelHint >= 2 && outChannels[1]) {
            std::memcpy(outChannels[1], outChannels[0], numFrames * sizeof(float));
        }
        t_pluginThreadRole = PluginThreadRole::Main;
    }

    bool isLoaded() const override { return m_isLoaded; }
    bool isBypassed() const override { return m_bypassed.load(std::memory_order_acquire); }

    // F-2 常量：在途 process 退出等待上界（正常一块 ~2.7ms，2s 防御极端
    // 长块）；泵任务有界等待（重新 activate 重插件 ~1-2s，10s 留余量）。
    static constexpr int kBypassInFlightWaitMs = 2000;
    static constexpr DWORD kBypassSwitchTimeoutMs = 10000;

    void setBypass(bool bypass) override {
        m_bypassed.store(bypass, std::memory_order_release);
        // 真旁路（2026-10-22，二次加强）：deactivate/activate 全停/全复
        // （deactivate 内含 stop_processing；与 VST3 setActive 级同语义，
        // 消 Ozone 级插件内部分析线程的残余卡顿）。恢复走完整 activate。
        //
        // F-2（2026-10-23）：deactivate/activate 曾直接在控制线程执行，
        // 与音频线程的 process() 并发，违反 CLAP 规范（deactivate 须在
        // stop_processing 之后且不在处理期间）；activate 重建全套总线，
        // 重插件 1-2s，更不可能在音频线程内联。现在只写原子请求态 +
        // 投递泵线程执行；链层 bypass 原子已先翻转（manager setBypassSlot
        // 先 store 再调本函数），切换期间本槽音频直通。
        scheduleBypassLifecycle(bypass);
    }

    bool bypassApplied() const override {
        return m_lifecycleBypassed.load(std::memory_order_acquire) ==
               m_bypassed.load(std::memory_order_acquire);
    }

    // F-2：生命周期切换投递共享泵线程（同模块复用一条 main 线程）。
    // 超时/泵死不内联重放（任务可能仍在队列，双线程 deactivate 更糟）。
    void scheduleBypassLifecycle(bool bypass) {
        auto apply = [this, bypass]() { applyBypassLifecycle(bypass); };
        if (m_pump && m_pump->isReady()) {
            (void)m_pump->postTaskAndWait(apply, kBypassSwitchTimeoutMs);
        } else {
            apply();
        }
    }

    // 仅在泵线程（或兜底控制线程）执行：先等在途 process() 退出，再切
    // 生命周期。CLAP activate() 有真实成功信号——失败时保持
    // m_lifecycleBypassed=true（停态），下次切换自动重试，绝不把激活
    // 失败谎报成已恢复。
    void applyBypassLifecycle(bool bypass) {
        if (m_lifecycleBypassed.load(std::memory_order_acquire) == bypass) {
            return;
        }
        for (int i = 0; i < kBypassInFlightWaitMs &&
                        m_inPluginProcess.load(std::memory_order_acquire); ++i) {
            Sleep(1);
        }
        // PLG-39: still processing after the wait -- abort switch, keep
        // applied state, retry on next toggle.
        if (m_inPluginProcess.load(std::memory_order_acquire)) return;
        if (bypass) {
            if (m_isActive.load(std::memory_order_acquire)) deactivate();
        } else if (!m_isActive.load(std::memory_order_acquire)) {
            (void)activate(m_sampleRate, m_maxBlockSize);
        }
        // 以实测激活态发布（成功→false=已恢复；失败→true=仍停，可重试）。
        m_lifecycleBypassed.store(
            !m_isActive.load(std::memory_order_acquire) || bypass,
            std::memory_order_release);
    }
    void setChannelHint(int channels) override {
        if (channels < 1) channels = 1;
        if (channels > auradsp::limits::kBusChannelsInt) {
            channels = auradsp::limits::kBusChannelsInt;
        }
        m_channelHint = static_cast<uint32_t>(channels);
    }
    uint32_t getLatency() const override { return m_meta.latency; }
    const PluginMetadata& getMetadata() const override { return m_meta; }
    PluginBusInfo busInfo() const override { return m_busInfo; }

    bool showEditor(const std::string& title = "") override {
        if (!m_isLoaded || !m_plugin) return false;
        m_editorTitle = title;
        if (m_editorOpen.load(std::memory_order_acquire) && m_editorHwnd && IsWindow(m_editorHwnd)) {
            ShowWindow(m_editorHwnd, SW_SHOW);
            // Z16：闪现置顶（SetForegroundWindow 跨进程常静默失败）。
            FlashEditorToFront(m_editorHwnd);
            return true;
        }
        if (!m_pump || !m_pump->isReady()) return false;

        // B3-②：create/get_size/容器/set_parent/show 全部在 plugin main 线程
        // （= JUCE message thread = 泵线程）执行。子窗口因此归泵线程所有，
        // WM_PAINT/输入由泵分发——白框与拖动无响应的根因（子窗口落在无泵
        // 的 caller 线程，拓扑探针 tid 实证）就此消除。caller 只等待有界
        // 结果，不参与 JUCE 锁竞争。
        bool ok = false;
        bool done = m_pump->postTaskAndWait([&]() { ok = showEditorOnMainThread(); }, 5000);
        if (!done) {
            AURADSP_WARN("[DBG CLAP showEditor] WARNING: editor task timed out; quarantining");
            m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }
        return ok;
    }

    // showEditor 的实体（在 CLAP plugin main 线程内执行）。
    bool showEditorOnMainThread() {
        // PLG-47: stale open state with a dead window -> close first.
        if ((m_editorOpen.load(std::memory_order_acquire) ||
             m_guiCreated.load(std::memory_order_acquire)) &&
            (!m_editorHwnd || !IsWindow(m_editorHwnd))) {
            closeEditorOnMainThread();
        }
        auto gui = reinterpret_cast<const clap_plugin_gui_t*>(
            m_plugin->get_extension(m_plugin, CLAP_EXT_GUI));
        if (!gui || !gui->create) return false;  // PLG-49
        // 编辑器窗口 API 按平台选：Win32 HWND / POSIX X11（E1）。
#if defined(_WIN32)
        constexpr const char* kEditorApi = CLAP_WINDOW_API_WIN32;
#else
        constexpr const char* kEditorApi = CLAP_WINDOW_API_X11;
#endif
        if (!gui->is_api_supported || !gui->is_api_supported(m_plugin, kEditorApi, false)) {
            return false;
        }

        AURADSP_DBG("[DBG CLAP showEditor] main thread: gui->create...");
        bool createRes = false;
        try {
            createRes = gui->create(m_plugin, kEditorApi, false);
        } catch (const std::exception& ex) {
            AURADSP_WARN_S("[DBG CLAP showEditor] gui->create exception: " << ex.what());
        } catch (...) {
            AURADSP_WARN("[DBG CLAP showEditor] gui->create unknown exception!");
        }
        AURADSP_DBG_S("[DBG CLAP showEditor] gui->create returned: " << createRes);
        if (!createRes) return false;
        m_guiCreated.store(true, std::memory_order_release);

        uint32_t width = 800, height = 600;
        if (gui->get_size) {
            try {
                gui->get_size(m_plugin, &width, &height);
            } catch (...) {}
        }
        if (width < 200) width = 800;
        if (height < 150) height = 600;

        EnsureClapWindowClassRegistered();

        // E1：标题由调用方决定；为空时退化到插件自报名。
        // 历史版本硬编码 L"[AuraDSP] " 前缀，Dart 侧构造的
        // "<name> - AuraDSP Host" 标题从未生效（C ABI 丢弃第三参）。
        std::wstring title = utf8ToWide(m_editorTitle.empty() ? m_meta.name : m_editorTitle);
        RECT rc = {0, 0, static_cast<LONG>(width), static_cast<LONG>(height)};
        DWORD style = WS_OVERLAPPEDWINDOW;
        AdjustWindowRect(&rc, style, FALSE);
        HWND hwnd = CreateWindowExW(
            0, L"AuraDSP_CLAP_Host_Window", title.c_str(),
            style, CW_USEDEFAULT, CW_USEDEFAULT,
            rc.right - rc.left, rc.bottom - rc.top,
            NULL, NULL, GetModuleHandleW(NULL), NULL);
        if (!hwnd) {
            // C1 修复记录：CreateWindow 失败时 gui->create 已成功，必须就地
            // destroy 回收插件 GUI，否则插件持有一个无父窗口的 GUI——后续
            // gui->destroy 在该状态下可能挂死（close 任务超时 → 实例被隔离）。
            AURADSP_WARN_S("[DBG CLAP showEditor] CreateWindowExW failed, err=" << GetLastError());
            if (m_guiCreated.exchange(false, std::memory_order_acq_rel) && gui) {
                try { if (gui->hide) gui->hide(m_plugin); } catch (...) {}
                try { if (gui->destroy) gui->destroy(m_plugin); } catch (...) {}
            }
            return false;
        }

        m_editorHwnd = hwnd;
        m_editorOpen.store(true, std::memory_order_release);
        // C1：实例指针挂到容器窗口，WM_CLOSE 经 WndProc 分发回本实例
        // （onEditorWmClose）；同时向共享泵登记，泵异常退出时兜底销毁。
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
        m_pump->registerEditor(hwnd);
        AURADSP_DBG_S("[DBG CLAP showEditor] hwnd created: " << hwnd);

        ShowWindow(hwnd, SW_SHOW);

        // [2] set_parent + show 在本线程（== 容器线程 == 泵线程）：
        //     插件子窗口由本线程创建，其 WM_PAINT/输入由本线程泵分发。
        clap_window_t win = {};
#if defined(_WIN32)
        win.api = CLAP_WINDOW_API_WIN32;
        win.win32 = hwnd;
#else
        win.api = CLAP_WINDOW_API_X11;
        win.x11 = static_cast<clap_xwnd>(reinterpret_cast<uintptr_t>(hwnd));
#endif
        AURADSP_DBG("[DBG CLAP showEditor] main thread: calling gui->set_parent...");
        bool setParentRes = false;
        try {
            if (gui->set_parent) setParentRes = gui->set_parent(m_plugin, &win);
        } catch (const std::exception& ex) {
            AURADSP_WARN_S("[DBG CLAP showEditor] gui->set_parent exception: " << ex.what());
        } catch (...) {
            AURADSP_WARN("[DBG CLAP showEditor] gui->set_parent unknown exception!");
        }
        AURADSP_DBG_S("[DBG CLAP showEditor] gui->set_parent returned: " << setParentRes);
        try {
            if (gui->show) gui->show(m_plugin);
        } catch (...) {}
        UpdateWindow(hwnd);

        // Z16：闪现置顶——插件窗口不被 Flutter App 压在下面。放在
        // set_parent/show 之后：子窗口挂载完成再抬升，z 序跟随稳定。
        FlashEditorToFront(hwnd);

        // C4：部分插件在 set_parent/show 之后才布局出真实尺寸（iZotope RX
        // 系列为代表），所以再取一次并同步容器与子窗口；异步布局的插件由
        // 尺寸稳定化定时器继续校正。
        if (!setParentRes) {
            // PLG-47: set_parent failed -- roll back instead of leaving
            // an empty container reported as open.
            closeEditorOnMainThread();
            return false;
        }
        pollEditorSizeClap(gui, width, height);
        resetSettleTicks();
        SetTimer(hwnd, kSizeSettleTimerId, 100, nullptr);

        auto timerExt = reinterpret_cast<const clap_plugin_timer_support_t*>(
            m_plugin->get_extension(m_plugin, CLAP_EXT_TIMER_SUPPORT));

        // Attach any previously registered timers to this new HWND
        {
            std::lock_guard<std::mutex> lock(m_timerMutex);
            for (auto& pair : m_timers) {
                UINT_PTR wid = SetTimer(hwnd, static_cast<UINT_PTR>(pair.first),
                                        pair.second.periodMs, NULL);
                if (wid != 0) {
                    pair.second.wid = wid;
                    m_timerIdMap[wid] = pair.first;
                }
            }
        }

        return setParentRes;
    }

    // C4：取 CLAP 插件自报尺寸；与当前容器不同且合理即同步容器
    // （其后的 WM_SIZE 由 WndProc 把子窗口铺满客户区）。泵线程上调用。
    void pollEditorSizeClap(const clap_plugin_gui_t* gui, uint32_t& curW, uint32_t& curH) {
        if (!gui || !m_editorHwnd || !IsWindow(m_editorHwnd)) return;
        uint32_t w = 0, h = 0;
        if (!gui->get_size) return;
        try {
            if (!gui->get_size(m_plugin, &w, &h)) return;
        } catch (...) { return; }
        // 合理性下限：太低视为"尚未布局"，不采信。
        if (w < 100 || h < 80) return;
        if (w == curW && h == curH) return;
        curW = w;
        curH = h;
        RECT nrc = {0, 0, static_cast<LONG>(w), static_cast<LONG>(h)};
        DWORD style = static_cast<DWORD>(GetWindowLongW(m_editorHwnd, GWL_STYLE));
        AdjustWindowRect(&nrc, style, FALSE);
        SetWindowPos(m_editorHwnd, NULL, 0, 0,
                     nrc.right - nrc.left, nrc.bottom - nrc.top,
                     SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    }

    // C4：容器定时器回调入口（泵线程，见 IPluginInstance::pollEditorSize）。
    void pollEditorSize() override {
        if (!m_editorHwnd || !IsWindow(m_editorHwnd)) return;
        uint32_t w = 0, h = 0;
        RECT rc;
        if (GetClientRect(m_editorHwnd, &rc)) {
            w = static_cast<uint32_t>(rc.right - rc.left);
            h = static_cast<uint32_t>(rc.bottom - rc.top);
        }
        auto gui = reinterpret_cast<const clap_plugin_gui_t*>(
            m_plugin->get_extension(m_plugin, CLAP_EXT_GUI));
        if (gui) pollEditorSizeClap(gui, w, h);
    }

    // C4：容器 WM_SIZE（泵线程）。CLAP 规范——宿主直接把子窗口 resize 到
    // 客户区。这是"拉大框后多出来的是空白"的根治点。
    void onEditorResize() override {
        if (!m_editorHwnd || !IsWindow(m_editorHwnd)) return;
        ResizeDirectChildren(m_editorHwnd);
    }

    void onTimer(uint32_t timerId) override {
        if (!m_plugin) return;
        clap_id cid = 0;
        {
            std::lock_guard<std::mutex> lock(m_timerMutex);
            auto it = m_timerIdMap.find(static_cast<UINT_PTR>(timerId));
            if (it != m_timerIdMap.end()) {
                cid = it->second;
            } else {
                auto directIt = m_timers.find(static_cast<clap_id>(timerId));
                if (directIt != m_timers.end()) {
                    cid = directIt->first;
                }
            }
        }
        if (cid == 0) return;
        auto timerExt = reinterpret_cast<const clap_plugin_timer_support_t*>(
            m_plugin->get_extension(m_plugin, CLAP_EXT_TIMER_SUPPORT));
        if (timerExt && timerExt->on_timer) {
            try {
                timerExt->on_timer(m_plugin, cid);
            } catch (...) {}
        }
    }

    static void safeHideAndDestroyClapGui(const clap_plugin_gui_t* gui, const clap_plugin_t* plugin) {
        if (!gui || !plugin) return;
#if defined(_MSC_VER)
        __try { if (gui->hide) gui->hide(plugin); } __except (EXCEPTION_EXECUTE_HANDLER) {}
        __try { if (gui->destroy) gui->destroy(plugin); } __except (EXCEPTION_EXECUTE_HANDLER) {}
#else
        try { if (gui->hide) gui->hide(plugin); } catch (...) {}
        try { if (gui->destroy) gui->destroy(plugin); } catch (...) {}
#endif
    }

    // closeEditor 的实体（在 CLAP plugin main 线程内执行）。
    void closeEditorOnMainThread() {
        auto gui = m_plugin ? reinterpret_cast<const clap_plugin_gui_t*>(
            m_plugin->get_extension(m_plugin, CLAP_EXT_GUI)) : nullptr;
        HWND hwnd = m_editorHwnd;
        // C4：卸尺寸稳定化定时器（走本路径时不经过 WM_CLOSE）。
        if (hwnd) KillTimer(hwnd, kSizeSettleTimerId);
        // 宿主侧定时器登记先清（窗口即将销毁）。
        {
            std::lock_guard<std::mutex> lock(m_timerMutex);
            for (auto& pair : m_timers) {
                if (hwnd && IsWindow(hwnd)) KillTimer(hwnd, pair.second.wid);
            }
            m_timerIdMap.clear();
        }
        // gui->hide/destroy 在本线程执行 —— 与 gui->create 同线程
        // （JUCE message thread），MessageManagerLock 无竞争（B3-② 重构，
        // 推翻 10-12「hide/destroy 必须在 caller」的结论——那个结论成立的
        // 前提是 create 在 caller 线程）。m_guiCreated 交换守卫防双执行。
        if (editorQuarantineMatch(m_meta.name, m_meta.path)) {
            AURADSP_WARN("[DBG CLAP closeEditor] quarantine: 插件自身 teardown 缺陷，跳过 gui->destroy");
            m_guiCreated.store(false, std::memory_order_release);
        } else if (m_guiCreated.exchange(false, std::memory_order_acq_rel) && gui) {
            safeHideAndDestroyClapGui(gui, m_plugin);
        }
        if (hwnd) {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
            if (m_pump) m_pump->unregisterEditor(hwnd);
            if (IsWindow(hwnd)) DestroyWindow(hwnd);
        }
        m_editorHwnd = nullptr;
        m_editorOpen.store(false, std::memory_order_release);
        AURADSP_DBG("[DBG CLAP closeEditor] closed on main thread");
    }

    // C1：用户点编辑器窗口 X —— WndProc 在泵线程上分发到此。已在 plugin
    // main 线程，直接执行收尾（与 gui->create 同线程，无锁竞争）。
    void onEditorWmClose() override {
        closeEditorOnMainThread();
    }

    void closeEditor() override {
        AURADSP_DBG("[DBG CLAP closeEditor] enter");
        if (!m_pump || !m_pump->isReady()) {
            m_editorOpen.store(false, std::memory_order_release);
            AURADSP_WARN("[DBG CLAP closeEditor] no clap main thread; skip");
            return;
        }
        bool done = m_pump->postTaskAndWait([&]() { closeEditorOnMainThread(); }, 3000);
        if (!done) {
            AURADSP_WARN("[DBG CLAP closeEditor] WARNING: close task timed out; quarantining");
            m_threadAbandoned.store(true, std::memory_order_release);
        }
        AURADSP_DBG("[DBG CLAP closeEditor] exit");
    }

    bool isEditorOpen() const override {
        // 状态轮询路径：必须非阻塞（2026-12-09 死锁定罪——POSIX
        // 垫片 IsWindow 等窗口表锁曾把 isolate 的状态查询拖死）。
        return m_editorOpen.load(std::memory_order_acquire) && m_editorHwnd != nullptr && isWindowAliveNonBlocking(m_editorHwnd);
    }

    struct ClapOstreamContext {
        std::ofstream* ofs;
        bool failed = false;
    };
    static int64_t clapOstreamWrite(const clap_ostream_t* stream, const void* buffer, uint64_t size) {
        auto ctx = reinterpret_cast<ClapOstreamContext*>(stream->ctx);
        // 写流校验（2026-11-08 审计·预设低1）：旧实现无条件返回请求
        // 字节数，磁盘满时插件以为写成功、宿主也报成功。
        if (ctx->failed) return -1;
        ctx->ofs->write(reinterpret_cast<const char*>(buffer), static_cast<std::streamsize>(size));
        if (!ctx->ofs->good()) {
            ctx->failed = true;
            return -1;
        }
        return static_cast<int64_t>(size);
    }

    bool savePreset(const std::string& filePath) override {
        if (!m_isLoaded || !m_plugin) return false;
        if (!m_pump || !m_pump->isReady()) return false;
        // CLAP state 属 main-thread 操作；JUCE 系插件可能触达 MessageManager，
        // 一律移入 plugin main 线程执行。
        bool ok = false;
        bool done = m_pump->postTaskAndWait([&]() {
            auto stateExt = reinterpret_cast<const clap_plugin_state_t*>(
                m_plugin->get_extension(m_plugin, CLAP_EXT_STATE));
            if (!stateExt || !stateExt->save) return;

            fs::path p(filePath);
            if (p.has_parent_path() && !fs::exists(p.parent_path())) {
                fs::create_directories(p.parent_path());
            }

            // 原子写（审计·预设中2 + PLG-55）：唯一 .tmp + fsync + rename；
            // 插件保存成功且写流无误、关闭无误后才覆盖目标。
            ok = preset_io::writeFileAtomic(
                filePath, [&](std::ofstream& ofs) {
                    ClapOstreamContext ctx{&ofs, false};
                    clap_ostream_t ostream = { &ctx, clapOstreamWrite };
                    return stateExt->save(m_plugin, &ostream) &&
                           !ctx.failed && ofs.good();
                });
        }, 5000);
        if (!done) m_threadAbandoned.store(true, std::memory_order_release);
        return done && ok;
    }

    struct ClapIstreamContext {
        std::ifstream* ifs;
        uint64_t total = 0;
        bool overCap = false;
    };
    // 流式读取的宿主侧字节上限（审计·预设信息项口径统一）：与 VST3
    // PLG-01 的 256MiB 对齐——流式本身不做无界分配，但总读取量仍设顶，
    // 防损坏/被替换的超大文件让插件无界吞入。
    static constexpr uint64_t kMaxPresetStreamBytes = 256ull * 1024 * 1024;
    static int64_t clapIstreamRead(const clap_istream_t* stream, void* buffer, uint64_t size) {
        auto ctx = reinterpret_cast<ClapIstreamContext*>(stream->ctx);
        if (ctx->overCap) return -1;
        ctx->ifs->read(reinterpret_cast<char*>(buffer), static_cast<std::streamsize>(size));
        const int64_t got = static_cast<int64_t>(ctx->ifs->gcount());
        ctx->total += static_cast<uint64_t>(got);
        if (ctx->total > kMaxPresetStreamBytes) {
            ctx->overCap = true;
            return -1;
        }
        return got;
    }

    bool loadPreset(const std::string& filePath) override {
        if (!m_isLoaded || !m_plugin) return false;
        if (!fs::exists(filePath)) return false;
        if (!m_pump || !m_pump->isReady()) return false;
        // 同 savePreset：CLAP state 属 main-thread 操作，移入 plugin main 线程。
        bool ok = false;
        bool done = m_pump->postTaskAndWait([&]() {
            auto stateExt = reinterpret_cast<const clap_plugin_state_t*>(
                m_plugin->get_extension(m_plugin, CLAP_EXT_STATE));
            if (!stateExt || !stateExt->load) return;

            std::ifstream ifs(filePath, std::ios::binary);
            if (!ifs) return;
            ClapIstreamContext ctx{&ifs};
            clap_istream_t istream = { &ctx, clapIstreamRead };
            ok = stateExt->load(m_plugin, &istream);
        }, 5000);
        if (!done) m_threadAbandoned.store(true, std::memory_order_release);
        return done && ok;
    }

    bool abandoned() const override {
        return m_threadAbandoned.load(std::memory_order_acquire);
    }

private:
    void initHostStruct() {
        m_mainThreadId = std::this_thread::get_id();

        m_host.clap_version = CLAP_VERSION;
        m_host.host_data = this;
        m_host.name = "AuraDSP";
        m_host.vendor = "AuraDSP Audio Engine";
        m_host.url = "https://github.com/li589/AuraDSP";
        m_host.version = auradsp_version();  // B-5：单源 AURADSP_VERSION（不再硬编码 1.0.0）
        m_host.get_extension = hostGetExtension;
        m_host.request_restart = hostRequestRestart;
        m_host.request_process = hostRequestProcess;
        m_host.request_callback = hostRequestCallback;

        // Initialize CLAP host extensions
        m_hostThreadCheck.is_main_thread = hostThreadCheckIsMain;
        m_hostThreadCheck.is_audio_thread = hostThreadCheckIsAudio;

        m_hostTimerSupport.register_timer = hostTimerRegister;
        m_hostTimerSupport.unregister_timer = hostTimerUnregister;

        m_hostGui.resize_hints_changed = hostGuiResizeHintsChanged;
        m_hostGui.request_resize = hostGuiRequestResize;
        m_hostGui.request_show = hostGuiRequestShow;
        m_hostGui.request_hide = hostGuiRequestHide;
        m_hostGui.closed = hostGuiClosed;

        m_hostLatency.changed = hostLatencyChanged;
        m_hostState.mark_dirty = hostStateMarkDirty;
        m_hostLog.log = hostLog;
    }

    static bool CLAP_ABI hostThreadCheckIsMain(const clap_host_t* host) {
        // PLG-44: main thread is the pump thread specifically, not
        // merely "not audio".
        if (!host || !host->host_data) return false;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        return self->m_pump && self->m_pump->isPumpThread();
    }

    static bool CLAP_ABI hostThreadCheckIsAudio(const clap_host_t* host) {
        return t_pluginThreadRole == PluginThreadRole::Audio;
    }

    static bool CLAP_ABI hostTimerRegister(const clap_host_t* host, uint32_t period_ms, clap_id* timer_id) {
        if (!host || !host->host_data || !timer_id) return false;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        std::lock_guard<std::mutex> lock(self->m_timerMutex);
        clap_id tid = self->m_nextTimerId++;
        *timer_id = tid;
        UINT period = (period_ms < 10) ? 10 : period_ms;
        if (self->m_editorHwnd && IsWindow(self->m_editorHwnd)) {
            UINT_PTR wid = SetTimer(self->m_editorHwnd, static_cast<UINT_PTR>(tid), period, NULL);
            if (wid == 0) return false;  // PLG-44: report failure honestly
            self->m_timers[tid] = TimerSlot{wid, period};
            self->m_timerIdMap[wid] = tid;
            return true;
        }
        self->m_timers[tid] = TimerSlot{static_cast<UINT_PTR>(tid), period};
        return true;
    }

    static bool CLAP_ABI hostTimerUnregister(const clap_host_t* host, clap_id timer_id) {
        if (!host || !host->host_data) return false;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        std::lock_guard<std::mutex> lock(self->m_timerMutex);
        auto it = self->m_timers.find(timer_id);
        if (it != self->m_timers.end()) {
            if (self->m_editorHwnd && IsWindow(self->m_editorHwnd)) {
                KillTimer(self->m_editorHwnd, it->second.wid);
            }
            self->m_timerIdMap.erase(it->second.wid);
            self->m_timers.erase(it);
            return true;
        }
        return false;
    }

    static void CLAP_ABI hostGuiResizeHintsChanged(const clap_host_t* host) {}

    static bool CLAP_ABI hostGuiRequestResize(const clap_host_t* host, uint32_t width, uint32_t height) {
        if (!host || !host->host_data) return false;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        if (self->m_editorHwnd && IsWindow(self->m_editorHwnd)) {
            RECT rc = {0, 0, static_cast<LONG>(width), static_cast<LONG>(height)};
            DWORD style = GetWindowLongW(self->m_editorHwnd, GWL_STYLE);
            AdjustWindowRect(&rc, style, FALSE);
            SetWindowPos(self->m_editorHwnd, NULL, 0, 0, rc.right - rc.left, rc.bottom - rc.top,
                         SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
            return true;
        }
        return false;
    }

    static bool CLAP_ABI hostGuiRequestShow(const clap_host_t* host) {
        if (!host || !host->host_data) return false;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        if (self->m_editorHwnd && IsWindow(self->m_editorHwnd)) {
            ShowWindow(self->m_editorHwnd, SW_SHOW);
            return true;
        }
        return false;
    }

    static bool CLAP_ABI hostGuiRequestHide(const clap_host_t* host) {
        if (!host || !host->host_data) return false;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        if (self->m_editorHwnd && IsWindow(self->m_editorHwnd)) {
            ShowWindow(self->m_editorHwnd, SW_HIDE);
            return true;
        }
        return false;
    }

    static void CLAP_ABI hostGuiClosed(const clap_host_t* host, bool was_destroyed) {
        if (!host || !host->host_data) return;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        self->m_editorOpen.store(false, std::memory_order_release);
    }

    static void CLAP_ABI hostLatencyChanged(const clap_host_t* host) {
        if (!host || !host->host_data) return;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        if (self->m_plugin) {
            auto latExt = reinterpret_cast<const clap_plugin_latency_t*>(
                self->m_plugin->get_extension(self->m_plugin, CLAP_EXT_LATENCY));
            if (latExt && latExt->get) {
                self->m_meta.latency = latExt->get(self->m_plugin);
            }
        }
    }

    static void CLAP_ABI hostStateMarkDirty(const clap_host_t* host) {}
    static void CLAP_ABI hostLog(const clap_host_t* host, clap_log_severity severity, const char* msg) {}

    static const void* CLAP_ABI hostGetExtension(const struct clap_host* host, const char* extension_id) {
        if (!host || !host->host_data || !extension_id) return nullptr;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        if (std::strcmp(extension_id, CLAP_EXT_THREAD_CHECK) == 0) {
            return &self->m_hostThreadCheck;
        }
        if (std::strcmp(extension_id, CLAP_EXT_TIMER_SUPPORT) == 0) {
            return &self->m_hostTimerSupport;
        }
        if (std::strcmp(extension_id, CLAP_EXT_GUI) == 0) {
            return &self->m_hostGui;
        }
        if (std::strcmp(extension_id, CLAP_EXT_LATENCY) == 0) {
            return &self->m_hostLatency;
        }
        if (std::strcmp(extension_id, CLAP_EXT_STATE) == 0) {
            return &self->m_hostState;
        }
        if (std::strcmp(extension_id, CLAP_EXT_LOG) == 0) {
            return &self->m_hostLog;
        }
        return nullptr;
    }

    static void hostRequestRestart(const struct clap_host* host) {
        // PLG-44: restart = deactivate/activate cycle on pump thread
        // (covers latency/port changes), coalesced.
        if (!host || !host->host_data) return;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        if (!self->m_pump || !self->m_pump->isReady()) return;
        if (self->m_restartPending.exchange(true, std::memory_order_acq_rel)) return;
        bool posted = self->m_pump->postTask([self]() {
            self->m_restartPending.store(false, std::memory_order_release);
            if (self->m_isActive.load(std::memory_order_acquire)) {
                self->deactivateImpl();
                (void)self->activateImpl(self->m_sampleRate, self->m_maxBlockSize);
            }
        });
        if (!posted) self->m_restartPending.store(false, std::memory_order_release);
    }
    static void hostRequestProcess(const struct clap_host* host) {}
    static void hostRequestCallback(const struct clap_host* host) {
        // PLG-44: deliver on_main_thread on the pump thread, coalesced.
        if (!host || !host->host_data) return;
        auto* self = static_cast<ClapPluginInstance*>(host->host_data);
        if (!self->m_pump || !self->m_pump->isReady()) return;
        if (self->m_callbackPending.exchange(true, std::memory_order_acq_rel)) return;
        bool posted = self->m_pump->postTask([self]() {
            self->m_callbackPending.store(false, std::memory_order_release);
            if (self->m_plugin && self->m_plugin->on_main_thread) {
                try { self->m_plugin->on_main_thread(self->m_plugin); } catch (...) {}
            }
        });
        if (!posted) self->m_callbackPending.store(false, std::memory_order_release);
    }

    void* m_module = nullptr;
    const clap_plugin_entry_t* m_entry = nullptr;
    // 模块级入口会话（entry init/deinit 的引用计数持有，见
    // module_entry_session.h）：load 成功后持有至 unload 释放。
    std::shared_ptr<ModuleEntrySession> m_entrySession;
    bool m_entrySessionHeld = false;
    const clap_plugin_factory_t* m_factory = nullptr;
    const clap_plugin_t* m_plugin = nullptr;
    clap_host_t m_host = {};

    clap_host_thread_check_t m_hostThreadCheck = {};
    clap_host_timer_support_t m_hostTimerSupport = {};
    clap_host_gui_t m_hostGui = {};
    clap_host_latency_t m_hostLatency = {};
    clap_host_state_t m_hostState = {};
    clap_host_log_t m_hostLog = {};

    std::thread::id m_mainThreadId;
    std::atomic<std::thread::id> m_audioThreadId{};

    std::mutex m_timerMutex;
    struct TimerSlot { UINT_PTR wid = 0; UINT periodMs = 20; };
    std::unordered_map<clap_id, TimerSlot> m_timers;  // PLG-44 period kept
    std::unordered_map<UINT_PTR, clap_id> m_timerIdMap;
    clap_id m_nextTimerId = 1;

    PluginMetadata m_meta;
    bool m_isLoaded = false;
    // F-2（2026-10-23）：m_isActive/m_bypassed 跨线程访问（控制线程
    // setBypass/activate/deactivate 写，音频线程 process 读）改原子——
    // 裸 bool 是数据竞争（UB），与 VST3 实例层及 manager 侧原子口径统一。
    // m_lifecycleBypassed = 生命周期（activate/deactivate）已应用态，
    // 泵线程切换完成后发布；音频线程见请求态与已应用态不一致时直通。
    // m_inPluginProcess = 插件 process() 在途标志：泵线程切生命周期前
    // 等它退出（CLAP 规范：deactivate 须在 stop_processing 之后、且不在
    // 处理期间调用）。
    std::atomic<bool> m_isActive{false};
    std::atomic<bool> m_bypassed{false};
    std::atomic<bool> m_lifecycleBypassed{false};
    std::atomic<bool> m_inPluginProcess{false};
    std::atomic<bool> m_callbackPending{false};  // PLG-44
    std::atomic<bool> m_restartPending{false};   // PLG-44
    double m_sampleRate = 48000.0;
    uint32_t m_maxBlockSize = 1024;
    int64_t m_continuousSamples = 0;

    uint32_t m_numInputPorts = 0;
    uint32_t m_numOutputPorts = 0;
    uint32_t m_mainInPort = 0;
    uint32_t m_mainOutPort = 0;
    uint32_t m_inChannels = 0;
    uint32_t m_outChannels = 0;
    uint32_t m_channelHint = 2;
    std::vector<int32_t> m_inPortChannels;
    std::vector<int32_t> m_outPortChannels;
    std::vector<clap_audio_buffer_t> m_inBufs;
    std::vector<clap_audio_buffer_t> m_outBufs;
    std::vector<std::vector<std::vector<float>>> m_auxInBuffers;
    std::vector<std::vector<float*>> m_auxInPtrs;
    std::vector<std::vector<std::vector<float>>> m_auxOutBuffers;
    std::vector<std::vector<float*>> m_auxOutPtrs;
    PluginBusInfo m_busInfo;

    // ---- 共享 plugin main 线程（C1 2026-10-12，按模块共享）----
    // B3 时为每实例一条线程；C1 多槽挂载同一 DLL 时 LoadLibrary 返回同一
    // 模块，两实例各建线程会互斥 JUCE MessageManager 归属 → 死锁，故改为
    // 按规范化二进制路径共享（ModulePumpThread::acquire），引用计数归零时
    // 线程才停。m_moduleKey 仅供诊断/对称性保留，acquire 的 key 即由它派生。
    std::shared_ptr<ModulePumpThread> m_pump;
    std::string m_moduleKey;
    // 线程挂死（任务超时）时置位：manager 据此把整个实例移入静态隔离区，
    // 而不是析构它（挂死线程仍引用 this，析构 = use-after-free）。
    std::atomic<bool> m_threadAbandoned{false};

    HWND m_editorHwnd = nullptr;
    // E1：调用方（Dart）传来的窗口标题。写入发生在任务提交之前，任务
    // 提交/执行的同步构成 happens-before，无竞争；
    // 为空时退化为 m_meta.name（见 showEditorOnMainThread 内标题构造）。
    std::string m_editorTitle;
    std::atomic<bool> m_editorOpen{false};
    // gui->create 已成功且尚未 destroy。closeEditor 会被调用多次
    // （unloadPluginSlotLocked 一次、unload() 内部一次），
    // 靠它保证 gui->hide/destroy 对一次 create 只执行一次。
    std::atomic<bool> m_guiCreated{false};
};
std::unique_ptr<IPluginInstance> createClapInstance() {
    return std::make_unique<ClapPluginInstance>();
}

} // namespace auradsp
