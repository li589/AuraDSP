#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <functional>
#include <initializer_list>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include "plugin_host.h"
#include "module_pump.h"

using namespace auradsp;

namespace {

class Gate {
public:
    void EnterAndWait() {
        std::unique_lock<std::mutex> lock(mutex);
        entered = true;
        cv.notify_all();
        cv.wait_for(lock, std::chrono::seconds(5), [this] { return released; });
    }

    bool WaitEntered() {
        std::unique_lock<std::mutex> lock(mutex);
        return cv.wait_for(lock, std::chrono::seconds(1), [this] { return entered; });
    }

    void Release() {
        std::lock_guard<std::mutex> lock(mutex);
        released = true;
        cv.notify_all();
    }

private:
    std::mutex mutex;
    std::condition_variable cv;
    bool entered = false;
    bool released = false;
};

class BlockingInstance : public IPluginInstance {
public:
    BlockingInstance(Gate* bypass, Gate* hint, Gate* secondBypass = nullptr)
        : m_bypass(bypass), m_hint(hint), m_secondBypass(secondBypass) {}

    bool load(const std::string&, const std::string&, const PluginMetadata*) override { return true; }
    void unload() override {}
    bool activate(double, uint32_t) override { return true; }
    void deactivate() override {}
    void process(float* const*, float* const*, uint32_t) override {}
    bool isLoaded() const override { return true; }
    bool isBypassed() const override { return false; }
    void setBypass(bool) override {
        const int call = m_bypassCalls.fetch_add(1, std::memory_order_relaxed);
        Gate* gate = call == 0 ? m_bypass : (call == 1 ? m_secondBypass : nullptr);
        if (gate) gate->EnterAndWait();
    }
    bool bypassApplied() const override { return true; }
    uint32_t getLatency() const override { return 0; }
    const PluginMetadata& getMetadata() const override { return m_meta; }
    void setChannelHint(int) override {
        if (m_hint) m_hint->EnterAndWait();
    }
    bool showEditor(const std::string&) override { return false; }
    void closeEditor() override {}
    bool isEditorOpen() const override { return false; }
    bool savePreset(const std::string&) override { return false; }
    bool loadPreset(const std::string&) override { return false; }

private:
    Gate* m_bypass;
    Gate* m_hint;
    Gate* m_secondBypass;
    std::atomic<int> m_bypassCalls{0};
    PluginMetadata m_meta;
};

bool WaitTrueWithin(const std::atomic<bool>& flag, std::chrono::milliseconds timeout) {
    const auto deadline = std::chrono::steady_clock::now() + timeout;
    while (!flag.load(std::memory_order_acquire) && std::chrono::steady_clock::now() < deadline)
        std::this_thread::yield();
    return flag.load(std::memory_order_acquire);
}

class InterleavedBlockingInstance : public BlockingInstance {
public:
    InterleavedBlockingInstance(Gate* bypass, Gate* transport,
                                std::atomic<bool>* destroyed, Gate* destructorRelease)
        : BlockingInstance(bypass, nullptr), m_transport(transport),
          m_destroyed(destroyed), m_destructorRelease(destructorRelease) {}
    ~InterleavedBlockingInstance() override {
        m_destroyed->store(true, std::memory_order_release);
        m_destructorRelease->EnterAndWait();
    }
    bool interleavedTransport() const override {
        m_transport->EnterAndWait();
        return true;
    }
    void processInterleaved(float*, uint32_t, uint32_t, uint32_t) override {}

private:
    Gate* m_transport;
    std::atomic<bool>* m_destroyed;
    Gate* m_destructorRelease;
};

class FailingActivateInstance : public BlockingInstance {
public:
    using BlockingInstance::BlockingInstance;
    bool activate(double, uint32_t) override { return false; }
};

bool WaitTrue(const std::atomic<bool>& flag) {
    return WaitTrueWithin(flag, std::chrono::milliseconds(500));
}

bool WaitFalseWithin(const std::atomic<bool>& flag, std::chrono::milliseconds timeout) {
    const auto deadline = std::chrono::steady_clock::now() + timeout;
    while (flag.load(std::memory_order_acquire) && std::chrono::steady_clock::now() < deadline)
        std::this_thread::yield();
    return !flag.load(std::memory_order_acquire);
}

bool ReturnsQuickly(const std::function<void()>& call, Gate* release) {
    std::atomic<bool> returned{false};
    std::thread worker([&] {
        call();
        returned.store(true, std::memory_order_release);
    });
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(500);
    while (!returned.load(std::memory_order_acquire) && std::chrono::steady_clock::now() < deadline)
        std::this_thread::yield();
    const bool quick = returned.load(std::memory_order_acquire);
    if (!quick) release->Release();
    worker.join();
    return quick;
}

int RunBypass() {
    Gate gate;
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(&gate, nullptr);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);

    std::atomic<bool> firstReturned{false};
    std::thread first([&] {
        manager.setBypassSlot(0, false);
        firstReturned.store(true, std::memory_order_release);
    });
    const bool entered = gate.WaitEntered();
    const bool quick = entered && WaitTrue(firstReturned) &&
                       ReturnsQuickly([&] { manager.setBypassSlot(0, true); }, &gate);
    const bool published = manager.isBypassedSlot(0);
    gate.Release();
    first.join();
    if (!quick || !published) {
        std::fprintf(stderr, "FAIL: bypass publication blocked behind plugin call\n");
        return 1;
    }
    puts("plugin bypass publication: nonblocking");
    return 0;
}

int RunStatus() {
    Gate gate;
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(&gate, nullptr);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    const std::string primed = manager.getStatusJsonSlot(0);

    std::thread first([&] { manager.setBypassSlot(0, false); });
    const bool entered = gate.WaitEntered();
    std::string status;
    const bool quick = entered && ReturnsQuickly([&] { status = manager.getStatusJsonSlot(0); }, &gate);
    const bool retained = status.find("\"slot\":0") != std::string::npos;
    gate.Release();
    first.join();
    if (!quick || !retained || primed.find("\"slot\":0") == std::string::npos) {
        std::fprintf(stderr, "FAIL: status polling blocked or lost cached state\n");
        return 1;
    }
    puts("plugin status polling: nonblocking cached snapshot");
    return 0;
}

int RunChannelHint() {
    Gate gate;
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(nullptr, &gate);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.m_slots[0].bypassReady.store(true, std::memory_order_release);

    std::atomic<bool> firstReturned{false};
    std::thread first([&] {
        manager.setChannelHint(8);
        firstReturned.store(true, std::memory_order_release);
    });
    const bool entered = gate.WaitEntered();
    const bool published = manager.getChannelHint() == 8;
    const bool gated = manager.isBypassedSlot(0);
    const bool quick = entered && WaitTrue(firstReturned) &&
                       ReturnsQuickly([&] { manager.setChannelHint(6); }, &gate);
    gate.Release();
    first.join();
    if (!quick || !published || !gated || manager.getChannelHint() != 6) {
        std::fprintf(stderr, "FAIL: channel-hint publication blocked behind plugin call\n");
        return 1;
    }
    puts("plugin channel-hint publication: nonblocking");
    return 0;
}

int RunReuse() {
    PluginHostManager manager;
    for (int terminal : {2, 3}) {
        manager.m_slots[0].taskState.store(terminal, std::memory_order_release);
        PluginHostManager::ControlTask task;
        task.slot = 0;
        task.type = PluginHostManager::ControlTask::Type::Unload;
        if (!manager.submitTaskLocked(std::move(task))) {
            std::fprintf(stderr, "FAIL: terminal task state %d rejected slot reuse\n", terminal);
            return 1;
        }
    }
    puts("plugin task terminal states: slot reuse accepted");
    return 0;
}

int RunFallbackStatus() {
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(nullptr, nullptr);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    std::string status;
    Gate held;
    std::thread holder([&] {
        std::lock_guard<std::recursive_mutex> lock(manager.m_hostMutex);
        held.EnterAndWait();
    });
    const bool lockHeld = held.WaitEntered();
    if (lockHeld) status = manager.getStatusJsonSlot(0);
    held.Release();
    holder.join();
    if (status.find("\"hasActive\":") == std::string::npos ||
        status.find("\"plugin\":") == std::string::npos) {
        std::fprintf(stderr, "FAIL: empty-cache status fallback is not valid JSON contract\n");
        return 1;
    }
    puts("plugin status fallback: valid atomic snapshot");
    return 0;
}

int RunBypassGeneration() {
    Gate first;
    Gate second;
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(&first, nullptr, &second);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.setBypassSlot(0, true);
    const bool firstEntered = first.WaitEntered();
    manager.setBypassSlot(0, false);
    first.Release();
    const bool secondEntered = second.WaitEntered();
    const bool ready = manager.m_slots[0].bypassReady.load(std::memory_order_acquire);
    second.Release();
    if (!firstEntered || !secondEntered || ready) {
        std::fprintf(stderr, "FAIL: stale bypass worker published readiness for newer request\n");
        return 1;
    }
    puts("plugin bypass generation: stale completion cannot publish readiness");
    return 0;
}

class CountingScaleInstance : public IPluginInstance {
public:
    explicit CountingScaleInstance(bool interleaved) : m_interleaved(interleaved) {}
    bool load(const std::string&, const std::string&, const PluginMetadata*) override { return true; }
    void unload() override {}
    bool activate(double, uint32_t) override { return true; }
    void deactivate() override {}
    void process(float* const* inCh, float* const* outCh, uint32_t n) override {
        m_calls.fetch_add(1, std::memory_order_relaxed);
        for (int c = 0; c < 2; ++c)
            for (uint32_t i = 0; i < n; ++i)
                outCh[c][i] = inCh[c][i] * 0.5f;
    }
    bool interleavedTransport() const override { return m_interleaved; }
    void processInterleaved(float* interleaved, uint32_t n,
                            uint32_t channels, uint32_t mask) override {
        m_calls.fetch_add(1, std::memory_order_relaxed);
        for (uint32_t ch = 0; ch < channels; ++ch) {
            if (!(mask & (1u << ch))) continue;
            for (uint32_t i = 0; i < n; ++i)
                interleaved[i * channels + ch] *= 0.5f;
        }
    }
    bool isLoaded() const override { return true; }
    bool isBypassed() const override { return false; }
    void setBypass(bool) override {}
    bool bypassApplied() const override { return applied.load(std::memory_order_acquire); }
    void MarkApplied(bool v) { applied.store(v, std::memory_order_release); }
    uint32_t getLatency() const override { return 0; }
    const PluginMetadata& getMetadata() const override { return m_meta; }
    bool showEditor(const std::string&) override { return false; }
    void closeEditor() override {}
    bool isEditorOpen() const override { return false; }
    bool savePreset(const std::string&) override { return false; }
    bool loadPreset(const std::string&) override { return false; }
    int Calls() const { return m_calls.load(std::memory_order_relaxed); }

private:
    bool m_interleaved;
    std::atomic<int> m_calls{0};
    std::atomic<bool> applied{true};
    PluginMetadata m_meta;
};

class SelfBypassInstance : public CountingScaleInstance {
public:
    explicit SelfBypassInstance(bool interleaved)
        : CountingScaleInstance(interleaved) {}
    void process(float* const* inCh, float* const* outCh, uint32_t n) override {
        CountingScaleInstance::process(inCh, outCh, n);
        m_selfBypassed.store(true, std::memory_order_release);
    }
    void processInterleaved(float* interleaved, uint32_t n,
                            uint32_t channels, uint32_t mask) override {
        CountingScaleInstance::processInterleaved(interleaved, n, channels, mask);
        m_selfBypassed.store(true, std::memory_order_release);
    }
    bool isBypassed() const override {
        return m_selfBypassed.load(std::memory_order_acquire);
    }

private:
    std::atomic<bool> m_selfBypassed{false};
};

/* PLG-50（2026-12-28）：CLAP/VST3 process 出错只置实例 m_bypassed；
 * manager 必须把实例自报旁路发布到槽快照，isBypassedSlot/状态 JSON
 * 与后续音频块都按旁路处理（不再只认手动旁路/故障闩锁）。 */
int RunProcessBypass() {
    for (bool interleaved : {false, true}) {
        PluginHostManager manager;
        if (!manager.ensureChannelScratch(64)) return 1;
        auto* inst = new SelfBypassInstance(interleaved);
        manager.m_slots[0].instance.reset(inst);
        manager.m_slots[0].hasActive.store(true, std::memory_order_release);
        manager.m_slots[0].bypassed.store(false, std::memory_order_release);
        manager.m_slots[0].bypassReady.store(true, std::memory_order_release);
        manager.m_channelHintApplying.store(false, std::memory_order_seq_cst);

        float inL[8], inR[8], outL[8], outR[8];
        for (int i = 0; i < 8; ++i) {
            inL[i] = 1.0f;
            inR[i] = -1.0f;
            outL[i] = 0.0f;
            outR[i] = 0.0f;
        }
        if (interleaved) {
            float buf[16];
            for (int i = 0; i < 8; ++i) {
                buf[i * 2] = 1.0f;
                buf[i * 2 + 1] = -1.0f;
            }
            manager.processSlotInterleaved(0, buf, 8, 2, 0x3u);
            if (inst->Calls() != 1 || buf[0] != 0.5f) {
                std::fprintf(stderr, "FAIL: PLG-50 interleaved first block (mode=%d)\n",
                             interleaved ? 1 : 0);
                return 1;
            }
            for (int i = 0; i < 8; ++i) {
                buf[i * 2] = 1.0f;
                buf[i * 2 + 1] = -1.0f;
            }
            manager.processSlotInterleaved(0, buf, 8, 2, 0x3u);
            if (inst->Calls() != 1 || buf[0] != 1.0f) {
                std::fprintf(stderr, "FAIL: PLG-50 interleaved self-bypass not gated (mode=%d)\n",
                             interleaved ? 1 : 0);
                return 1;
            }
        } else {
            float* inPtrs[2] = {inL, inR};
            float* outPtrs[2] = {outL, outR};
            manager.processSlot(0, inPtrs, outPtrs, 8, 2, 2);
            if (inst->Calls() != 1 || outL[0] != 0.5f) {
                std::fprintf(stderr, "FAIL: PLG-50 flat first block (mode=%d)\n",
                             interleaved ? 1 : 0);
                return 1;
            }
            manager.processSlot(0, inPtrs, outPtrs, 8, 2, 2);
            if (inst->Calls() != 1 || outL[0] != 1.0f || outR[0] != -1.0f) {
                std::fprintf(stderr, "FAIL: PLG-50 flat self-bypass not gated (mode=%d)\n",
                             interleaved ? 1 : 0);
                return 1;
            }
        }
        const bool bypassed = manager.isBypassedSlot(0);
        const std::string status = manager.getStatusJsonSlot(0);
        if (!bypassed || status.find("\"bypassed\":true") == std::string::npos) {
            std::fprintf(stderr, "FAIL: PLG-50 instance bypass not published (mode=%d)\n",
                         interleaved ? 1 : 0);
            return 1;
        }
        manager.unloadPluginSlot(0);
    }
    puts("plugin process self-bypass: published to slot snapshot");
    return 0;
}

int RunBypassFastReady() {
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(nullptr, nullptr);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.m_slots[0].bypassed.store(true, std::memory_order_release);

    manager.setBypassSlot(0, false);
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(500);
    while (!manager.m_slots[0].bypassReady.load(std::memory_order_acquire) &&
           std::chrono::steady_clock::now() < deadline)
        std::this_thread::yield();
    const bool ready = manager.m_slots[0].bypassReady.load(std::memory_order_acquire);
    const bool bypassed = manager.isBypassedSlot(0);
    if (bypassed || !ready) {
        std::fprintf(stderr, "FAIL: fast unbypass never published bypassReady\n");
        return 1;
    }
    puts("plugin fast unbypass: readiness published asynchronously");
    return 0;
}

/* T6（2026-12-17，owner 裁定 B）：applied=false 时 manager 不得发布
 * bypassReady；槽保持直通、状态 JSON 如实显示旁路。applied=true 后
 * 下一次 toggle 才转 ready。 */
int RunBypassApplied() {
    PluginHostManager manager;
    auto* inst = new CountingScaleInstance(false);
    manager.m_slots[0].instance.reset(inst);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.m_slots[0].bypassed.store(true, std::memory_order_release);
    manager.m_slots[0].bypassReady.store(true, std::memory_order_release);

    inst->MarkApplied(false);
    manager.setBypassSlot(0, false);
    /* [RV18-ENG-33] 先等控制线程消费（bypassReady 被撤销）再断言，
     * 否则 bypassed 初值 true 使断言竞态自证。 */
    const bool consumed = WaitFalseWithin(manager.m_slots[0].bypassReady,
                                          std::chrono::milliseconds(1000));
    const bool gated = consumed && manager.isBypassedSlot(0);
    const std::string status = manager.getStatusJsonSlot(0);
    if (!gated || status.find("\"bypassed\":true") == std::string::npos) {
        std::fprintf(stderr,
                     "FAIL: unapplied bypass published ready (gated=%d)\n",
                     gated ? 1 : 0);
        return 1;
    }

    inst->MarkApplied(true);
    manager.setBypassSlot(0, false);
    const bool ready = WaitTrueWithin(manager.m_slots[0].bypassReady,
                                      std::chrono::milliseconds(1000));
    if (!ready || manager.isBypassedSlot(0)) {
        std::fprintf(stderr,
                     "FAIL: applied bypass never published ready (ready=%d)\n",
                     ready ? 1 : 0);
        return 1;
    }
    puts("plugin bypass applied state: readiness follows instance actual");
    return 0;
}

int RunInterleavedGate() {
    PluginHostManager manager;
    if (!manager.ensureChannelScratch(64)) return 1;
    for (bool interleaved : {false, true}) {
        auto* inst = new CountingScaleInstance(interleaved);
        manager.m_slots[0].instance.reset(inst);
        manager.m_slots[0].hasActive.store(true, std::memory_order_release);
        manager.m_slots[0].bypassed.store(false, std::memory_order_release);
        manager.m_slots[0].bypassReady.store(false, std::memory_order_release);
        manager.m_channelHintApplying.store(false, std::memory_order_seq_cst);

        float buf[16] = {};
        for (float& v : buf) v = 1.0f;
        manager.processSlotInterleaved(0, buf, 8, 2, 0x3u);
        if (inst->Calls() != 0 || buf[0] != 1.0f) {
            std::fprintf(stderr, "FAIL: processSlotInterleaved bypassed !bypassReady (mode=%d)\n",
                         interleaved ? 1 : 0);
            return 1;
        }

        manager.m_slots[0].bypassReady.store(true, std::memory_order_release);
        manager.m_channelHintApplying.store(true, std::memory_order_seq_cst);
        manager.processSlotInterleaved(0, buf, 8, 2, 0x3u);
        if (inst->Calls() != 0 || buf[0] != 1.0f) {
            std::fprintf(stderr, "FAIL: processSlotInterleaved ran during channelHintApplying (mode=%d)\n",
                         interleaved ? 1 : 0);
            return 1;
        }

        manager.m_channelHintApplying.store(false, std::memory_order_seq_cst);
        manager.processSlotInterleaved(0, buf, 8, 2, 0x3u);
        if (inst->Calls() != 1 || buf[0] != 0.5f) {
            std::fprintf(stderr, "FAIL: processSlotInterleaved did not process when ready (mode=%d)\n",
                         interleaved ? 1 : 0);
            return 1;
        }
        manager.unloadPluginSlot(0);
    }
    puts("plugin interleaved gating: respects bypassReady and channelHintApplying");
    return 0;
}

int RunInterleavedUnload() {
    Gate transport;
    Gate destructorRelease;
    PluginHostManager manager;
    if (!manager.ensureChannelScratch(64)) return 1;
    std::atomic<bool> destroyed{false};
    std::atomic<bool> processorReturned{false};
    auto* instance = new InterleavedBlockingInstance(nullptr, &transport, &destroyed,
                                                     &destructorRelease);
    manager.m_slots[0].instance.reset(instance);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.m_slots[0].bypassReady.store(true, std::memory_order_release);

    float buffer[16] = {};
    std::thread processor([&] {
        manager.processSlotInterleaved(0, buffer, 8, 2, 0x3u);
        processorReturned.store(true, std::memory_order_release);
    });
    const bool entered = transport.WaitEntered();
    std::thread unloader([&] { manager.unloadPluginSlot(0); });
    const bool detached = entered && WaitFalseWithin(
        manager.m_slots[0].hasActive, std::chrono::milliseconds(200));
    const bool destroyedEarly = destroyed.load(std::memory_order_acquire);
    transport.Release();
    const bool returned = WaitTrueWithin(processorReturned, std::chrono::milliseconds(500));
    destructorRelease.Release();
    processor.join();
    unloader.join();
    if (!detached || destroyedEarly || !returned) {
        std::fprintf(stderr, "FAIL: interleaved instance was destroyed before transport probe returned\n");
        return 1;
    }
    puts("plugin interleaved lifetime: guarded before instance access");
    return 0;
}

int RunUnloadWithoutHostLock() {
    Gate bypass;
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(&bypass, nullptr);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.setBypassSlot(0, true);
    const bool entered = bypass.WaitEntered();

    std::thread unloader([&] { manager.unloadPluginSlot(0); });
    const bool detached = WaitFalseWithin(
        manager.m_slots[0].hasActive, std::chrono::milliseconds(200));
    bool hostLockAvailable = false;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(200);
    while (std::chrono::steady_clock::now() < deadline) {
        std::unique_lock<std::recursive_mutex> lock(manager.m_hostMutex, std::try_to_lock);
        if (lock.owns_lock()) {
            hostLockAvailable = true;
            break;
        }
        std::this_thread::yield();
    }
    bypass.Release();
    unloader.join();
    if (!entered || !detached || !hostLockAvailable) {
        std::fprintf(stderr, "FAIL: unload held host mutex while bypass RPC was blocked\n");
        return 1;
    }
    puts("plugin unload lifetime: host mutex released before RPC drain");
    return 0;
}

int RunUnbypassNonblocking() {
    Gate bypass;
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<BlockingInstance>(&bypass, nullptr);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.setBypassSlot(0, true);
    const bool entered = bypass.WaitEntered();
    std::atomic<bool> callerStarted{false};
    std::atomic<bool> returned{false};
    std::thread caller([&] {
        callerStarted.store(true, std::memory_order_release);
        manager.setBypassSlot(0, false);
        returned.store(true, std::memory_order_release);
    });
    const bool quick = entered && WaitTrueWithin(callerStarted, std::chrono::milliseconds(100)) &&
                       WaitTrueWithin(returned, std::chrono::milliseconds(80));
    bypass.Release();
    caller.join();
    if (!quick) {
        std::fprintf(stderr, "FAIL: unbypass waited for asynchronous plugin readiness\n");
        return 1;
    }
    puts("plugin unbypass publication: nonblocking");
    return 0;
}

int RunReactivateFailure() {
    PluginHostManager manager;
    manager.m_slots[0].instance = std::make_unique<FailingActivateInstance>(nullptr, nullptr);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.updateFormat(48000.0, 256);
    if (manager.hasActivePluginSlot(0) || !manager.m_slots[0].fault.load(std::memory_order_acquire)) {
        std::fprintf(stderr, "FAIL: failed reactivation republished an active slot\n");
        return 1;
    }
    puts("plugin reactivation failure: remains inactive and faulted");
    return 0;
}

/* R-C07（2026-12-01）：控制工排队延迟量化。场景：槽 0 的插件
 * setBypass 在 Gate 上阻塞 2 s（模拟 VST3 GUI 泵 / 跨进程 RPC
 * 卡顿），期间对槽 1 连续发布 bypass 切换与 channel hint，
 * 测三组分布：①发布调用耗时（调用线程，C-07 的非阻塞性）、
 * ②实例侧生效延迟（基线 vs 阻塞期——单控制工的排队代价）、
 * ③RT 侧原子读代理（isBypassedSlot/getLatencySlot 每块必走）
 * 的单次耗时。断言：阻塞期发布 P99 < 50 ms（旧设计为 10 s 量
 * 级）；基线生效 P95 < 100 ms；阻塞期最终生效 > 1 s（排队被
 * 实测到而非假定）且 < 4 s；RT 代理单次 < 5 ms。 */
class TimingInstance : public IPluginInstance {
public:
    explicit TimingInstance(Gate* firstBypassGate = nullptr)
        : m_gate(firstBypassGate) {}
    bool load(const std::string&, const std::string&, const PluginMetadata*) override { return true; }
    void unload() override {}
    bool activate(double, uint32_t) override { return true; }
    void deactivate() override {}
    void process(float* const*, float* const*, uint32_t) override {}
    bool isLoaded() const override { return true; }
    bool isBypassed() const override { return false; }
    void setBypass(bool v) override {
        const int call = m_calls.fetch_add(1, std::memory_order_relaxed);
        {
            std::lock_guard<std::mutex> lock(m_mu);
            m_entries.push_back({std::chrono::steady_clock::now(), v});
        }
        if (call == 0 && m_gate) m_gate->EnterAndWait();
    }
    bool bypassApplied() const override { return true; }
    uint32_t getLatency() const override { return 0; }
    const PluginMetadata& getMetadata() const override { return m_meta; }
    void setChannelHint(int) override {}
    bool showEditor(const std::string&) override { return false; }
    void closeEditor() override {}
    bool isEditorOpen() const override { return false; }
    bool savePreset(const std::string&) override { return false; }
    bool loadPreset(const std::string&) override { return false; }

    size_t entryCount() {
        std::lock_guard<std::mutex> lock(m_mu);
        return m_entries.size();
    }
    bool lastEntry(std::chrono::steady_clock::time_point* t, bool* v) {
        std::lock_guard<std::mutex> lock(m_mu);
        if (m_entries.empty()) return false;
        *t = m_entries.back().first;
        *v = m_entries.back().second;
        return true;
    }

private:
    Gate* m_gate;
    std::atomic<int> m_calls{0};
    std::mutex m_mu;
    std::vector<std::pair<std::chrono::steady_clock::time_point, bool>> m_entries;
    PluginMetadata m_meta;
};

double PercentileMs(std::vector<double> xs, double p) {
    std::sort(xs.begin(), xs.end());
    if (xs.empty()) return 0.0;
    size_t idx = (size_t)std::ceil(p / 100.0 * (double)xs.size());
    if (idx == 0) idx = 1;
    if (idx > xs.size()) idx = xs.size();
    return xs[idx - 1];
}

int RunQueueStats() {
    using namespace std::chrono;
    Gate gate;
    PluginHostManager manager;
    auto* slot0 = new TimingInstance(&gate);
    auto* slot1 = new TimingInstance();
    manager.m_slots[0].instance.reset(slot0);
    manager.m_slots[0].hasActive.store(true, std::memory_order_release);
    manager.m_slots[1].instance.reset(slot1);
    manager.m_slots[1].hasActive.store(true, std::memory_order_release);

    auto ms = [](steady_clock::duration d) {
        return duration_cast<duration<double, std::milli>>(d).count();
    };

    /* 基线：worker 空闲时槽 1 的发布/生效分布。 */
    std::vector<double> basePub, baseApply;
    for (int i = 0; i < 60; ++i) {
        const bool v = (i % 2) == 0;
        const size_t before = slot1->entryCount();
        const auto t0 = steady_clock::now();
        manager.setBypassSlot(1, v);
        basePub.push_back(ms(steady_clock::now() - t0));
        const auto deadline = t0 + seconds(2);
        bool landed = false;
        while (steady_clock::now() < deadline) {
            if (slot1->entryCount() > before) {
                steady_clock::time_point et; bool ev;
                if (slot1->lastEntry(&et, &ev) && ev == v) {
                    baseApply.push_back(ms(et - t0));
                    landed = true;
                }
                break;
            }
            std::this_thread::yield();
        }
        if (!landed) {
            std::fprintf(stderr, "FAIL: baseline bypass sync did not land\n");
            return 1;
        }
        std::this_thread::sleep_for(milliseconds(3));
    }

    /* 阻塞期：槽 0 的实例调用卡住控制工 2 s。 */
    manager.setBypassSlot(0, true);
    if (!gate.WaitEntered()) {
        std::fprintf(stderr, "FAIL: blocking instance never entered\n");
        return 1;
    }
    std::thread releaser([&] {
        std::this_thread::sleep_for(milliseconds(2000));
        gate.Release();
    });
    std::vector<double> blkPub, blkHintPub, rtProxy;
    steady_clock::time_point tLastToggle;
    bool lastVal = false;
    for (int i = 0; i < 40; ++i) {
        const bool v = (i % 2) == 0;
        const auto t0 = steady_clock::now();
        manager.setBypassSlot(1, v);
        blkPub.push_back(ms(steady_clock::now() - t0));
        tLastToggle = t0;
        lastVal = v;
        if (i % 2 == 0) {
            const auto h0 = steady_clock::now();
            manager.setChannelHint((i % 4 == 0) ? 2 : 8);
            blkHintPub.push_back(ms(steady_clock::now() - h0));
        }
        for (int k = 0; k < 75; ++k) {
            const auto r0 = steady_clock::now();
            (void)manager.isBypassedSlot(1);
            (void)manager.getLatencySlot(1);
            rtProxy.push_back(ms(steady_clock::now() - r0));
        }
        std::this_thread::sleep_for(milliseconds(10));
    }
    /* 等最终状态在实例侧生效（排队在 Gate 释放后才轮到槽 1）。 */
    double finalApply = -1.0;
    {
        const auto deadline = steady_clock::now() + seconds(6);
        while (steady_clock::now() < deadline) {
            steady_clock::time_point et; bool ev;
            if (slot1->lastEntry(&et, &ev) && ev == lastVal &&
                et > tLastToggle) {
                finalApply = ms(et - tLastToggle);
                break;
            }
            std::this_thread::sleep_for(milliseconds(1));
        }
    }
    releaser.join();

    std::printf("queue_stats baseline publish  P50 %.3f P95 %.3f P99 %.3f ms\n",
                PercentileMs(basePub, 50), PercentileMs(basePub, 95),
                PercentileMs(basePub, 99));
    std::printf("queue_stats baseline apply    P50 %.3f P95 %.3f P99 %.3f ms\n",
                PercentileMs(baseApply, 50), PercentileMs(baseApply, 95),
                PercentileMs(baseApply, 99));
    std::printf("queue_stats blocked publish   P50 %.3f P95 %.3f P99 %.3f ms\n",
                PercentileMs(blkPub, 50), PercentileMs(blkPub, 95),
                PercentileMs(blkPub, 99));
    std::printf("queue_stats blocked hint pub  P50 %.3f P95 %.3f P99 %.3f ms\n",
                PercentileMs(blkHintPub, 50), PercentileMs(blkHintPub, 95),
                PercentileMs(blkHintPub, 99));
    std::printf("queue_stats rt proxy          P99 %.4f max %.4f ms\n",
                PercentileMs(rtProxy, 99),
                *std::max_element(rtProxy.begin(), rtProxy.end()));
    std::printf("queue_stats blocked final apply %.1f ms\n", finalApply);

    bool ok = true;
    if (PercentileMs(blkPub, 99) >= 50.0) ok = false;
    if (PercentileMs(blkHintPub, 99) >= 50.0) ok = false;
    if (PercentileMs(baseApply, 95) >= 100.0) ok = false;
    if (finalApply < 1000.0 || finalApply >= 4000.0) ok = false;
    if (*std::max_element(rtProxy.begin(), rtProxy.end()) >= 5.0) ok = false;
    if (!ok) {
        std::fprintf(stderr, "FAIL: queue_stats thresholds missed\n");
        return 1;
    }
    puts("plugin control queue stats: within thresholds");
    return 0;
}

#ifndef _WIN32
// PLG-01/02/37: pump task outcome reporting and late-execution safety.
int RunPump() {
    using namespace std::chrono;
    // 1) Throwing task must report failure, not success.
    {
        auto pump = ModulePumpThread::acquire("plg-test-throw");
        if (!pump) return 1;
        if (pump->postTaskAndWait([] { throw 42; }, 2000)) {
            std::fprintf(stderr, "FAIL pump: throwing task reported success\n");
            return 1;
        }
    }
    // 2) Queued task that times out must never execute afterwards
    //    (its captures may reference a destroyed stack frame).
    {
        auto pump = ModulePumpThread::acquire("plg-test-cancel");
        if (!pump) return 1;
        Gate gate;
        if (!pump->postTask([&gate] { gate.EnterAndWait(); })) return 1;
        if (!gate.WaitEntered()) return 1;
        std::atomic<bool> ran{false};
        const bool ok = pump->postTaskAndWait(
            [&ran] { ran.store(true); }, 150);
        gate.Release();
        std::this_thread::sleep_for(milliseconds(300));
        if (ok || ran.load()) {
            std::fprintf(stderr, "FAIL pump: timed-out queued task executed late (ok=%d ran=%d)\n",
                         ok ? 1 : 0, ran.load() ? 1 : 0);
            return 1;
        }
    }
    // 3) Task discarded by poisoning must report failure promptly.
    {
        auto pump = ModulePumpThread::acquire("plg-test-discard");
        if (!pump) return 1;
        Gate gate;
        if (!pump->postTask([&gate] { gate.EnterAndWait(); })) return 1;
        if (!gate.WaitEntered()) return 1;
        pump->postTask([] { throw 7; });
        std::atomic<bool> ran{false};
        std::atomic<bool> result{true};
        std::atomic<long long> elapsedMs{-1};
        std::thread waiter([&] {
            const auto t0 = steady_clock::now();
            result.store(pump->postTaskAndWait(
                [&ran] { ran.store(true); }, 5000));
            elapsedMs.store(duration_cast<milliseconds>(
                                steady_clock::now() - t0).count());
        });
        std::this_thread::sleep_for(milliseconds(100));
        gate.Release();
        waiter.join();
        if (result.load() || ran.load() || elapsedMs.load() > 2000) {
            std::fprintf(stderr,
                         "FAIL pump: discarded task result=%d ran=%d elapsed=%lld\n",
                         result.load() ? 1 : 0, ran.load() ? 1 : 0,
                         elapsedMs.load());
            return 1;
        }
    }
    // 4) Self-call from the pump thread runs inline instead of deadlocking.
    {
        auto pump = ModulePumpThread::acquire("plg-test-self");
        if (!pump) return 1;
        std::atomic<bool> innerRan{false};
        std::atomic<bool> innerOk{false};
        const bool ok = pump->postTaskAndWait([&] {
            innerOk.store(pump->postTaskAndWait(
                [&innerRan] { innerRan.store(true); }, 500));
        }, 2000);
        if (!ok || !innerOk.load() || !innerRan.load()) {
            std::fprintf(stderr, "FAIL pump: self-call ok=%d innerOk=%d innerRan=%d\n",
                         ok ? 1 : 0, innerOk.load() ? 1 : 0,
                         innerRan.load() ? 1 : 0);
            return 1;
        }
    }
    puts("plugin pump task outcomes: ok");
    return 0;
}
#endif

/* T7（2026-12-17）：泵任务结果——Ran / CancelledBeforeStart / Threw / RanLate。
 * VST2 的“未出队不隔离”依赖该区分；这里分别用独立泵验证三种返回。 */
int RunPumpOutcome() {
    using Pump = ModulePumpThread;
    using O = Pump::TaskOutcome;

    auto ran = Pump::acquire("auradsp-test-pump-outcome-ran");
    if (!ran || !ran->isReady()) {
        std::fprintf(stderr, "FAIL: outcome pump (ran) not ready\n");
        return 1;
    }
    O out = O::CancelledBeforeStart;
    const bool okRan = ran->postTaskAndWait([] {}, 2000, &out);
    const bool ranOk = okRan && out == O::Ran;
    if (!ranOk) {
        std::fprintf(stderr, "FAIL: normal task outcome ok=%d class=%d\n",
                     okRan ? 1 : 0, (int)out);
        return 1;
    }

    auto threw = Pump::acquire("auradsp-test-pump-outcome-threw");
    if (!threw || !threw->isReady()) {
        std::fprintf(stderr, "FAIL: outcome pump (throw) not ready\n");
        return 1;
    }
    out = O::CancelledBeforeStart;
    const bool okThrew = threw->postTaskAndWait(
        [] { throw std::runtime_error("test-pump-throw"); }, 2000, &out);
    if (okThrew || out != O::Threw) {
        std::fprintf(stderr, "FAIL: throwing task outcome ok=%d class=%d\n",
                     okThrew ? 1 : 0, (int)out);
        return 1;
    }

    /* [RV18-ENG-33] 排队超时取消 = CancelledBeforeStart（捕获未触碰）：
     * 先占泵 400ms，再投递短超时任务。 */
    std::thread blocker([&] {
        threw->postTaskAndWait(
            [] { std::this_thread::sleep_for(std::chrono::milliseconds(400)); },
            2000, nullptr);
    });
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    out = O::Ran;
    const bool okCancelled = threw->postTaskAndWait([] {}, 50, &out);
    blocker.join();
    if (okCancelled || out != O::CancelledBeforeStart) {
        std::fprintf(stderr, "FAIL: cancelled pump outcome ok=%d class=%d\n",
                     okCancelled ? 1 : 0, (int)out);
        return 1;
    }
    /* [RV18-ENG-33] 已运行但超截止 = RanLate。 */
    out = O::CancelledBeforeStart;
    const bool okLate = ran->postTaskAndWait(
        [] { std::this_thread::sleep_for(std::chrono::milliseconds(300)); },
        50, &out);
    if (okLate || out != O::RanLate) {
        std::fprintf(stderr, "FAIL: late task outcome ok=%d class=%d\n",
                     okLate ? 1 : 0, (int)out);
        return 1;
    }
    puts("module pump outcomes: ran / threw / cancelled / ran-late");
    return 0;
}

} // namespace

int main(int argc, char** argv) {
    const char* mode = (argc > 1) ? argv[1] : "bypass";
    if (strcmp(mode, "bypass") == 0) return RunBypass();
    if (strcmp(mode, "status") == 0) return RunStatus();
    if (strcmp(mode, "hint") == 0) return RunChannelHint();
    if (strcmp(mode, "reuse") == 0) return RunReuse();
    if (strcmp(mode, "fallback") == 0) return RunFallbackStatus();
    if (strcmp(mode, "generation") == 0) return RunBypassGeneration();
    if (strcmp(mode, "ready") == 0) return RunBypassFastReady();
    if (strcmp(mode, "applied") == 0) return RunBypassApplied();
    if (strcmp(mode, "process_bypass") == 0) return RunProcessBypass();
    if (strcmp(mode, "outcome") == 0) return RunPumpOutcome();
    if (strcmp(mode, "interleaved") == 0) return RunInterleavedGate();
    if (strcmp(mode, "interleaved_unload") == 0) return RunInterleavedUnload();
    if (strcmp(mode, "unload_lock") == 0) return RunUnloadWithoutHostLock();
    if (strcmp(mode, "unbypass") == 0) return RunUnbypassNonblocking();
    if (strcmp(mode, "reactivate_fail") == 0) return RunReactivateFailure();
    if (strcmp(mode, "queue_stats") == 0) return RunQueueStats();
#ifndef _WIN32
    if (strcmp(mode, "pump") == 0) return RunPump();
#endif
    std::fprintf(stderr, "unknown mode: %s\n", mode);
    return 2;
}
