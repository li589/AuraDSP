#include "plugin_host.h"
#include "auradsp_engine.h"
#include "debug_log.h"
#include "module_entry_session.h"
#include "module_pump.h"
#include "platform/port/module.h"
#include "plugin_bundle.h"
#include "plugin_metadata_util.h"
#include "plugins/plugin_limits.h"
#include "plugins/formats/transport_clock.h"
#include "plugins/preset_io.h"
#include "vst3_metadata.h"
#include "win32_util.h"

#include <functional>

#include <steinberg/vst3_static.h>
#if defined(_WIN32)
#include <windows.h>
#endif  // 非 Windows：Win32 类型/惰性 API 由 platform/posix 兼容层提供（二期阶段一）

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>
#include <thread>
#if !defined(_WIN32)
#include <poll.h>
#endif

namespace fs = std::filesystem;

namespace auradsp {

static Steinberg::Vst::SpeakerArrangement arrangementForChannels(int channels) {
    switch (channels) {
        case 1: return Steinberg::Vst::SpeakerArr::kMono;
        case 4: return Steinberg::Vst::SpeakerArr::k40Music;
        case 6: return Steinberg::Vst::SpeakerArr::k51;
        case 8: return Steinberg::Vst::SpeakerArr::k71Music;
        default: return Steinberg::Vst::SpeakerArr::kStereo;
    }
}

// VST3 COM 胶水（P1 自 host_com.cpp 并入：唯一消费者是 Vst3PluginInstance）
class Vst3MemoryStream : public Steinberg::IBStream {
public:
    Vst3MemoryStream() = default;
    virtual ~Vst3MemoryStream() = default;

    Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::IBStream::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = this;
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }

    Steinberg::uint32 PLUGIN_API addRef() override {
        return ++m_ref;
    }

    Steinberg::uint32 PLUGIN_API release() override {
        Steinberg::uint32 r = --m_ref;
        if (r == 0) delete this;
        return r;
    }

    Steinberg::tresult PLUGIN_API read(void* buffer, Steinberg::int32 numBytes, Steinberg::int32* numBytesRead) override {
        if (numBytes < 0 || !buffer) return Steinberg::kInvalidArgument;
        size_t available = (m_pos < m_data.size()) ? (m_data.size() - m_pos) : 0;
        size_t toRead = (std::min)(static_cast<size_t>(numBytes), available);
        if (toRead > 0) {
            std::memcpy(buffer, m_data.data() + m_pos, toRead);
            m_pos += toRead;
        }
        if (numBytesRead) *numBytesRead = static_cast<Steinberg::int32>(toRead);
        return Steinberg::kResultOk;
    }

    Steinberg::tresult PLUGIN_API write(void* buffer, Steinberg::int32 numBytes, Steinberg::int32* numBytesWritten) override {
        if (numBytes < 0 || !buffer) return Steinberg::kInvalidArgument;
        if (m_pos + numBytes > m_data.size()) {
            m_data.resize(m_pos + numBytes);
        }
        std::memcpy(m_data.data() + m_pos, buffer, static_cast<size_t>(numBytes));
        m_pos += static_cast<size_t>(numBytes);
        if (numBytesWritten) *numBytesWritten = numBytes;
        return Steinberg::kResultOk;
    }

    Steinberg::tresult PLUGIN_API seek(Steinberg::int64 pos, Steinberg::int32 mode, Steinberg::int64* result) override {
        Steinberg::int64 newPos = static_cast<Steinberg::int64>(m_pos);
        switch (mode) {
            case kIBSeekSet: newPos = pos; break;
            case kIBSeekCur: newPos += pos; break;
            case kIBSeekEnd: newPos = static_cast<Steinberg::int64>(m_data.size()) + pos; break;
            default: return Steinberg::kInvalidArgument;
        }
        if (newPos < 0) return Steinberg::kInvalidArgument;
        m_pos = static_cast<size_t>(newPos);
        if (result) *result = newPos;
        return Steinberg::kResultOk;
    }

    Steinberg::tresult PLUGIN_API tell(Steinberg::int64* pos) override {
        if (!pos) return Steinberg::kInvalidArgument;
        *pos = static_cast<Steinberg::int64>(m_pos);
        return Steinberg::kResultOk;
    }

    std::vector<uint8_t> m_data;
    size_t m_pos = 0;
    std::atomic<Steinberg::uint32> m_ref{1};
};

//------------------------------------------------------------------------------
// AuraDSP VST3 Host Application & Component Handler
//------------------------------------------------------------------------------
class AuraComponentHandler;

class AuraComponentHandler2Impl : public Steinberg::Vst::IComponentHandler2 {
public:
    AuraComponentHandler* parent = nullptr;

    virtual Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override;
    virtual Steinberg::uint32 PLUGIN_API addRef() override { return 1000; }
    virtual Steinberg::uint32 PLUGIN_API release() override { return 1000; }

    virtual Steinberg::tresult PLUGIN_API setDirty(Steinberg::TBool state) override {
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API requestOpenEditor(Steinberg::FIDString name = Steinberg::Vst::ViewType::kEditor) override {
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API startGroupEdit() override {
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API finishGroupEdit() override {
        return Steinberg::kResultOk;
    }
};

class AuraComponentHandler : public Steinberg::Vst::IComponentHandler {
public:
    // Set by the owning instance: restartComponent(kLatencyChanged)
    // must re-query the processor latency, otherwise a VST3 plugin
    // whose latency changes via preset/parameter has no refresh
    // path short of reactivation (CLAP and VST2 both self-refresh).
    std::function<void(Steinberg::int32)> onRestartComponent;
    // Set by the owning instance: GUI knob edits arrive here and MUST be
    // recorded for delivery to the processor via process() parameter
    // changes (VST3 hosting contract). Dropping them (the pre-2026-12-09
    // stub) made every editor knob turn a no-op for the audio path.
    std::function<void(Steinberg::Vst::ParamID, Steinberg::Vst::ParamValue)>
        onPerformEdit;
    AuraComponentHandler2Impl m_handler2;
    AuraComponentHandler() {
        m_handler2.parent = this;
    }
    virtual ~AuraComponentHandler() = default;

    // FUnknown
    virtual Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::Vst::IComponentHandler::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IComponentHandler*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        if (std::memcmp(_iid, Steinberg::Vst::IComponentHandler2::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IComponentHandler2*>(&m_handler2);
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }
    virtual Steinberg::uint32 PLUGIN_API addRef() override { return 1000; }
    virtual Steinberg::uint32 PLUGIN_API release() override { return 1000; }

    // IComponentHandler
    virtual Steinberg::tresult PLUGIN_API beginEdit(Steinberg::Vst::ParamID id) override {
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API performEdit(Steinberg::Vst::ParamID id, Steinberg::Vst::ParamValue valueNormalized) override {
        if (onPerformEdit) onPerformEdit(id, valueNormalized);
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API endEdit(Steinberg::Vst::ParamID id) override {
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API restartComponent(Steinberg::int32 flags) override {
        if (onRestartComponent) onRestartComponent(flags);
        return Steinberg::kResultOk;
    }
};

inline Steinberg::tresult PLUGIN_API AuraComponentHandler2Impl::queryInterface(const Steinberg::TUID _iid, void** obj) {
    if (!parent) return Steinberg::kInvalidArgument;
    return parent->queryInterface(_iid, obj);
}

class AuraHostApplication;

class AuraPlugInterfaceSupportImpl : public Steinberg::Vst::IPlugInterfaceSupport {
public:
    AuraHostApplication* parent = nullptr;

    virtual Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override;
    virtual Steinberg::uint32 PLUGIN_API addRef() override { return 1000; }
    virtual Steinberg::uint32 PLUGIN_API release() override { return 1000; }

    virtual Steinberg::tresult PLUGIN_API isPlugInterfaceSupported(const Steinberg::TUID _iid) override {
        return Steinberg::kResultTrue;
    }
};

class AuraAttributeList : public Steinberg::Vst::IAttributeList {
private:
    std::atomic<uint32_t> m_refCount{1};
    std::unordered_map<std::string, Steinberg::int64> m_ints;
    std::unordered_map<std::string, double> m_floats;
    std::unordered_map<std::string, std::vector<Steinberg::Vst::TChar>> m_strings;
    std::unordered_map<std::string, std::vector<uint8_t>> m_binaries;

public:
    AuraAttributeList() = default;
    virtual ~AuraAttributeList() = default;

    virtual Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::Vst::IAttributeList::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IAttributeList*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }
    virtual Steinberg::uint32 PLUGIN_API addRef() override {
        return ++m_refCount;
    }
    virtual Steinberg::uint32 PLUGIN_API release() override {
        uint32_t r = --m_refCount;
        if (r == 0) delete this;
        return r;
    }

    virtual Steinberg::tresult PLUGIN_API setInt(AttrID id, Steinberg::int64 value) override {
        if (!id) return Steinberg::kInvalidArgument;
        m_ints[id] = value;
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API getInt(AttrID id, Steinberg::int64& value) override {
        if (!id) return Steinberg::kInvalidArgument;
        auto it = m_ints.find(id);
        if (it != m_ints.end()) {
            value = it->second;
            return Steinberg::kResultOk;
        }
        return Steinberg::kResultFalse;
    }
    virtual Steinberg::tresult PLUGIN_API setFloat(AttrID id, double value) override {
        if (!id) return Steinberg::kInvalidArgument;
        m_floats[id] = value;
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API getFloat(AttrID id, double& value) override {
        if (!id) return Steinberg::kInvalidArgument;
        auto it = m_floats.find(id);
        if (it != m_floats.end()) {
            value = it->second;
            return Steinberg::kResultOk;
        }
        return Steinberg::kResultFalse;
    }
    virtual Steinberg::tresult PLUGIN_API setString(AttrID id, const Steinberg::Vst::TChar* string) override {
        if (!id || !string) return Steinberg::kInvalidArgument;
        std::vector<Steinberg::Vst::TChar> vec;
        while (*string) {
            vec.push_back(*string++);
        }
        vec.push_back(0);
        m_strings[id] = std::move(vec);
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API getString(AttrID id, Steinberg::Vst::TChar* string, Steinberg::uint32 sizeInBytes) override {
        if (!id || !string || sizeInBytes == 0) return Steinberg::kInvalidArgument;
        auto it = m_strings.find(id);
        if (it != m_strings.end()) {
            const auto& vec = it->second;
            Steinberg::uint32 bytesToCopy = static_cast<Steinberg::uint32>(vec.size() * sizeof(Steinberg::Vst::TChar));
            if (bytesToCopy > sizeInBytes) bytesToCopy = sizeInBytes;
            std::memcpy(string, vec.data(), bytesToCopy);
            Steinberg::uint32 maxChars = sizeInBytes / sizeof(Steinberg::Vst::TChar);
            if (maxChars > 0) {
                string[maxChars - 1] = 0;
            }
            return Steinberg::kResultOk;
        }
        return Steinberg::kResultFalse;
    }
    virtual Steinberg::tresult PLUGIN_API setBinary(AttrID id, const void* data, Steinberg::uint32 sizeInBytes) override {
        if (!id || !data) return Steinberg::kInvalidArgument;
        const uint8_t* p = static_cast<const uint8_t*>(data);
        m_binaries[id] = std::vector<uint8_t>(p, p + sizeInBytes);
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API getBinary(AttrID id, const void*& data, Steinberg::uint32& sizeInBytes) override {
        if (!id) return Steinberg::kInvalidArgument;
        auto it = m_binaries.find(id);
        if (it != m_binaries.end()) {
            data = it->second.data();
            sizeInBytes = static_cast<Steinberg::uint32>(it->second.size());
            return Steinberg::kResultOk;
        }
        data = nullptr;
        sizeInBytes = 0;
        return Steinberg::kResultFalse;
    }
};

class AuraMessage : public Steinberg::Vst::IMessage {
private:
    std::atomic<uint32_t> m_refCount{1};
    std::string m_messageId;
    AuraAttributeList* m_attributes = nullptr;

public:
    AuraMessage() {
        m_attributes = new AuraAttributeList();
    }
    virtual ~AuraMessage() {
        if (m_attributes) {
            m_attributes->release();
            m_attributes = nullptr;
        }
    }

    virtual Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::Vst::IMessage::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IMessage*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }
    virtual Steinberg::uint32 PLUGIN_API addRef() override {
        return ++m_refCount;
    }
    virtual Steinberg::uint32 PLUGIN_API release() override {
        uint32_t r = --m_refCount;
        if (r == 0) delete this;
        return r;
    }

    virtual Steinberg::FIDString PLUGIN_API getMessageID() override {
        return m_messageId.c_str();
    }
    virtual void PLUGIN_API setMessageID(Steinberg::FIDString id) override {
        if (id) m_messageId = id;
        else m_messageId.clear();
    }
    virtual Steinberg::Vst::IAttributeList* PLUGIN_API getAttributes() override {
        return m_attributes;
    }
};

class AuraPlugFrame : public Steinberg::IPlugFrame, public Steinberg::Linux::IRunLoop {
public:
    HWND m_hwnd = nullptr;
    std::shared_ptr<ModulePumpThread> m_pump;

    struct TimerEntry {
        Steinberg::Linux::ITimerHandler* handler = nullptr;
        uint64_t intervalMs = 0;
        std::chrono::steady_clock::time_point nextDue;
    };
    struct FdEntry {
        Steinberg::Linux::IEventHandler* handler = nullptr;
        int fd = -1;
    };

    std::mutex m_loopMutex;
    std::vector<TimerEntry> m_timers;
    std::vector<FdEntry> m_fds;
    std::thread m_loopThread;
    std::atomic<bool> m_loopRunning{false};
    /* 回调存活令牌（2026-12-09）：循环线程把 onTimer/onFDIsSet 以裸
     * handler 指针投递到泵线程队列——stopLoop 只能阻止新投递，排队中
     * 的任务在 view 释放后仍会执行、踩进已释放的插件对象（2026-12-09
     * 16:00 孤儿回调 SIGSEGV 定罪链一支）。令牌随每轮 start 新建、
     * stop 时先行作废，投递任务执行前验令牌，过期自弃。 */
    std::shared_ptr<std::atomic<bool>> m_aliveToken;

    void stopLoop() {
        {
            std::lock_guard<std::mutex> lock(m_loopMutex);
            if (m_aliveToken) {
                m_aliveToken->store(false, std::memory_order_release);
                m_aliveToken.reset();
            }
        }
        if (!m_loopRunning.exchange(false)) return;
        if (m_loopThread.joinable()) {
            m_loopThread.join();
        }
        std::lock_guard<std::mutex> lock(m_loopMutex);
        m_timers.clear();
        m_fds.clear();
    }

    void startLoopIfNeededLocked() {
        if (m_loopRunning) return;
        if (m_timers.empty() && m_fds.empty()) return;
        m_loopRunning = true;
        auto token = std::make_shared<std::atomic<bool>>(true);
        m_aliveToken = token;
        m_loopThread = std::thread([this, token]() {
            while (m_loopRunning) {
                std::vector<Steinberg::Linux::ITimerHandler*> dueTimers;
#if !defined(_WIN32)
                std::vector<pollfd> pfds;
                std::vector<Steinberg::Linux::IEventHandler*> handlers;
#endif
                int waitTimeoutMs = 50;

                {
                    std::lock_guard<std::mutex> lock(m_loopMutex);
                    if (m_timers.empty() && m_fds.empty()) {
                        waitTimeoutMs = 50;
                    } else {
                        const auto now = std::chrono::steady_clock::now();
                        int64_t minWait = 50;
                        for (auto& t : m_timers) {
                            if (now >= t.nextDue) {
                                dueTimers.push_back(t.handler);
                                t.nextDue = now + std::chrono::milliseconds(t.intervalMs);
                                minWait = 0;
                            } else {
                                int64_t d = std::chrono::duration_cast<std::chrono::milliseconds>(t.nextDue - now).count();
                                if (d < minWait) minWait = d;
                            }
                        }
                        if (minWait > 50) minWait = 50;
                        if (minWait < 1 && dueTimers.empty()) minWait = 1;
                        waitTimeoutMs = static_cast<int>(minWait);
                    }

#if !defined(_WIN32)
                    for (const auto& fe : m_fds) {
                        pollfd pfd{};
                        pfd.fd = fe.fd;
                        pfd.events = POLLIN;
                        pfds.push_back(pfd);
                        handlers.push_back(fe.handler);
                    }
#endif
                }

                for (auto* th : dueTimers) {
                    if (m_pump) {
                        m_pump->postTask([th, token]() {
                            if (token->load(std::memory_order_acquire)) {
                                try { th->onTimer(); } catch (...) {}
                            }
                        });
                    } else if (token->load(std::memory_order_acquire)) {
                        try { th->onTimer(); } catch (...) {}
                    }
                }

                if (!m_loopRunning) break;

#if !defined(_WIN32)
                if (!pfds.empty()) {
                    int r = ::poll(pfds.data(), static_cast<nfds_t>(pfds.size()), waitTimeoutMs);
                    if (r > 0 && m_loopRunning) {
                        for (size_t i = 0; i < pfds.size(); ++i) {
                            if (pfds[i].revents & (POLLIN | POLLHUP | POLLERR)) {
                                auto* eh = handlers[i];
                                int fd = pfds[i].fd;
                                if (m_pump) {
                                    m_pump->postTask([eh, fd, token]() {
                                        if (token->load(std::memory_order_acquire)) {
                                            try { eh->onFDIsSet(fd); } catch (...) {}
                                        }
                                    });
                                } else if (token->load(std::memory_order_acquire)) {
                                    try { eh->onFDIsSet(fd); } catch (...) {}
                                }
                            }
                        }
                    }
                } else
#endif
                {
                    std::this_thread::sleep_for(std::chrono::milliseconds(waitTimeoutMs > 0 ? waitTimeoutMs : 1));
                }
            }
        });
    }

    virtual ~AuraPlugFrame() {
        stopLoop();
    }

    virtual Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::IPlugFrame::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::IPlugFrame*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        if (std::memcmp(_iid, Steinberg::Linux::IRunLoop::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Linux::IRunLoop*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }
    virtual Steinberg::uint32 PLUGIN_API addRef() override { return 1000; }
    virtual Steinberg::uint32 PLUGIN_API release() override { return 1000; }

    virtual Steinberg::tresult PLUGIN_API resizeView(Steinberg::IPlugView* view, Steinberg::ViewRect* newSize) override {
        if (!view || !newSize) return Steinberg::kInvalidArgument;
        int newWidth = newSize->right - newSize->left;
        int newHeight = newSize->bottom - newSize->top;
        if (m_hwnd && IsWindow(m_hwnd)) {
            RECT rc = {0, 0, newWidth, newHeight};
            AdjustWindowRect(&rc, GetWindowLong(m_hwnd, GWL_STYLE), FALSE);
            SetWindowPos(m_hwnd, NULL, 0, 0, rc.right - rc.left, rc.bottom - rc.top, SWP_NOMOVE | SWP_NOZORDER);
        }
        return view->onSize(newSize);
    }

    virtual Steinberg::tresult PLUGIN_API registerEventHandler(Steinberg::Linux::IEventHandler *handler, Steinberg::Linux::FileDescriptor fd) override {
        if (!handler || fd < 0) return Steinberg::kInvalidArgument;
        std::lock_guard<std::mutex> lock(m_loopMutex);
        m_fds.push_back({handler, fd});
        startLoopIfNeededLocked();
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API unregisterEventHandler(Steinberg::Linux::IEventHandler *handler) override {
        if (!handler) return Steinberg::kInvalidArgument;
        std::lock_guard<std::mutex> lock(m_loopMutex);
        m_fds.erase(std::remove_if(m_fds.begin(), m_fds.end(), [handler](const FdEntry& e) {
            return e.handler == handler;
        }), m_fds.end());
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API registerTimer(Steinberg::Linux::ITimerHandler *handler, Steinberg::Linux::TimerInterval milliseconds) override {
        if (!handler || milliseconds == 0) return Steinberg::kInvalidArgument;
        std::lock_guard<std::mutex> lock(m_loopMutex);
        auto due = std::chrono::steady_clock::now() + std::chrono::milliseconds(milliseconds);
        m_timers.push_back({handler, milliseconds, due});
        startLoopIfNeededLocked();
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API unregisterTimer(Steinberg::Linux::ITimerHandler *handler) override {
        if (!handler) return Steinberg::kInvalidArgument;
        std::lock_guard<std::mutex> lock(m_loopMutex);
        m_timers.erase(std::remove_if(m_timers.begin(), m_timers.end(), [handler](const TimerEntry& e) {
            return e.handler == handler;
        }), m_timers.end());
        return Steinberg::kResultOk;
    }
};

class AuraHostApplication : public Steinberg::Vst::IHostApplication {
public:
    AuraPlugInterfaceSupportImpl m_plugSupport;
    AuraHostApplication() {
        m_plugSupport.parent = this;
    }
    virtual ~AuraHostApplication() = default;

    // FUnknown
    Steinberg::Linux::IRunLoop* m_runLoop = nullptr;

    virtual Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::Vst::IHostApplication::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IHostApplication*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        if (std::memcmp(_iid, Steinberg::Linux::IRunLoop::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            if (m_runLoop) {
                *obj = static_cast<Steinberg::Linux::IRunLoop*>(m_runLoop);
                addRef();
                return Steinberg::kResultOk;
            }
        }
        if (std::memcmp(_iid, Steinberg::Vst::IPlugInterfaceSupport::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IPlugInterfaceSupport*>(&m_plugSupport);
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }
    virtual Steinberg::uint32 PLUGIN_API addRef() override { return 1000; }
    virtual Steinberg::uint32 PLUGIN_API release() override { return 1000; }

    // IHostApplication
    virtual Steinberg::tresult PLUGIN_API getName(Steinberg::Vst::String128 name) override {
        if (!name) return Steinberg::kInvalidArgument;
        const wchar_t* hostName = L"AuraDSP Host";
        for (int i = 0; i < 127 && hostName[i]; ++i) {
            name[i] = static_cast<Steinberg::Vst::TChar>(hostName[i]);
            name[i + 1] = 0;
        }
        return Steinberg::kResultOk;
    }
    virtual Steinberg::tresult PLUGIN_API createInstance(Steinberg::TUID cid, Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        *obj = nullptr;

        if (std::memcmp(cid, Steinberg::Vst::IMessage::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            AuraMessage* msg = new AuraMessage();
            Steinberg::tresult res = msg->queryInterface(_iid, obj);
            msg->release();
            AURADSP_DBG_S("[DBG VST3] createInstance IMessage res=" << res << " ptr=" << *obj);
            return res;
        }
        if (std::memcmp(cid, Steinberg::Vst::IAttributeList::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            AuraAttributeList* attr = new AuraAttributeList();
            Steinberg::tresult res = attr->queryInterface(_iid, obj);
            attr->release();
            AURADSP_DBG_S("[DBG VST3] createInstance IAttributeList res=" << res << " ptr=" << *obj);
            return res;
        }

        char cbuf[64], ibuf[64];
        snprintf(cbuf, sizeof(cbuf), "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
            (unsigned char)cid[0], (unsigned char)cid[1], (unsigned char)cid[2], (unsigned char)cid[3],
            (unsigned char)cid[4], (unsigned char)cid[5], (unsigned char)cid[6], (unsigned char)cid[7],
            (unsigned char)cid[8], (unsigned char)cid[9], (unsigned char)cid[10], (unsigned char)cid[11],
            (unsigned char)cid[12], (unsigned char)cid[13], (unsigned char)cid[14], (unsigned char)cid[15]);
        snprintf(ibuf, sizeof(ibuf), "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
            (unsigned char)_iid[0], (unsigned char)_iid[1], (unsigned char)_iid[2], (unsigned char)_iid[3],
            (unsigned char)_iid[4], (unsigned char)_iid[5], (unsigned char)_iid[6], (unsigned char)_iid[7],
            (unsigned char)_iid[8], (unsigned char)_iid[9], (unsigned char)_iid[10], (unsigned char)_iid[11],
            (unsigned char)_iid[12], (unsigned char)_iid[13], (unsigned char)_iid[14], (unsigned char)_iid[15]);
        AURADSP_WARN_S("[DBG VST3] AuraHostApplication::createInstance unsupported cid=" << cbuf << " iid=" << ibuf);
        return Steinberg::kNotImplemented;
    }
};

inline Steinberg::tresult PLUGIN_API AuraPlugInterfaceSupportImpl::queryInterface(const Steinberg::TUID _iid, void** obj) {
    if (!parent) return Steinberg::kInvalidArgument;
    return parent->queryInterface(_iid, obj);
}

// editorQuarantineMatch 与 auradsp_plugin_set_editor_quarantine_list 已提升至 plugin_host_manager.cpp 跨格式共享

/* GUI 编辑回灌用的 IParameterChanges 实现（2026-12-09）：固定容量、
 * 单点队列（偏移 0），实例复用同一对象逐块填充——RT 路径零分配。
 * 引用计数沿本文件 AuraComponentHandler 的常数桩口径（对象生命周期
 * 由实例持有，远长于单次 process() 调用）。 */
class AuraParamValueQueue : public Steinberg::Vst::IParamValueQueue {
public:
    static constexpr int kMaxPoints = 512;
    Steinberg::Vst::ParamID paramId = 0;
    Steinberg::int32 offsets[kMaxPoints];
    Steinberg::Vst::ParamValue values[kMaxPoints];
    int pointCount = 0;
    bool used = false;

    void reset() {
        pointCount = 0;
        used = false;
    }
    // 宿主侧预置单点（输入方向：GUI 编辑回灌，偏移 0）。
    void setSingle(Steinberg::Vst::ParamValue v) {
        offsets[0] = 0;
        values[0] = v;
        pointCount = 1;
        used = true;
    }

    Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::Vst::IParamValueQueue::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IParamValueQueue*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }
    Steinberg::uint32 PLUGIN_API addRef() override { return 1000; }
    Steinberg::uint32 PLUGIN_API release() override { return 1000; }

    Steinberg::Vst::ParamID PLUGIN_API getParameterId() override { return paramId; }
    Steinberg::int32 PLUGIN_API getPointCount() override { return pointCount; }
    Steinberg::tresult PLUGIN_API getPoint(Steinberg::int32 index, Steinberg::int32& sampleOffset,
                                           Steinberg::Vst::ParamValue& outValue) override {
        if (index < 0 || index >= pointCount) return Steinberg::kInvalidArgument;
        sampleOffset = offsets[index];
        outValue = values[index];
        return Steinberg::kResultOk;
    }
    Steinberg::tresult PLUGIN_API addPoint(Steinberg::int32 sampleOffset,
                                           Steinberg::Vst::ParamValue v,
                                           Steinberg::int32& index) override {
        // 输出方向：插件在 process() 内回写参数（如表针/增益还原值）。
        if (pointCount >= kMaxPoints) return Steinberg::kResultFalse;
        index = pointCount++;
        offsets[index] = sampleOffset;
        values[index] = v;
        used = true;
        return Steinberg::kResultOk;
    }
};

class AuraParamChanges : public Steinberg::Vst::IParameterChanges {
public:
    static constexpr int kMaxQueues = 256;
    AuraParamValueQueue queues[kMaxQueues];
    int count = 0;

    void reset() {
        count = 0;
        for (int i = 0; i < kMaxQueues; ++i) queues[i].reset();
    }
    bool add(Steinberg::Vst::ParamID id, Steinberg::Vst::ParamValue v) {
        if (count >= kMaxQueues) return false;
        auto& q = queues[count++];
        q.paramId = id;
        q.setSingle(v);
        return true;
    }

    Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid, void** obj) override {
        if (!obj) return Steinberg::kInvalidArgument;
        if (std::memcmp(_iid, Steinberg::FUnknown::iid.toTUID(), sizeof(Steinberg::TUID)) == 0 ||
            std::memcmp(_iid, Steinberg::Vst::IParameterChanges::iid.toTUID(), sizeof(Steinberg::TUID)) == 0) {
            *obj = static_cast<Steinberg::Vst::IParameterChanges*>(this);
            addRef();
            return Steinberg::kResultOk;
        }
        *obj = nullptr;
        return Steinberg::kNoInterface;
    }
    Steinberg::uint32 PLUGIN_API addRef() override { return 1000; }
    Steinberg::uint32 PLUGIN_API release() override { return 1000; }

    Steinberg::int32 PLUGIN_API getParameterCount() override { return count; }
    Steinberg::Vst::IParamValueQueue* PLUGIN_API getParameterData(Steinberg::int32 index) override {
        if (index < 0 || index >= count) return nullptr;
        return &queues[index];
    }
    Steinberg::Vst::IParamValueQueue* PLUGIN_API addParameterData(
            const Steinberg::Vst::ParamID& id, Steinberg::int32& index) override {
        for (int i = 0; i < count; ++i) {
            if (queues[i].paramId == id) { index = i; return &queues[i]; }
        }
        if (!add(id, 0.0)) { index = -1; return nullptr; }
        index = count - 1;
        return &queues[index];
    }
};

class Vst3PluginInstance : public IPluginInstance {
public:
    Vst3PluginInstance() {
        m_componentHandler.onRestartComponent = [this](Steinberg::int32 flags) {
            if ((flags & Steinberg::Vst::kLatencyChanged) != 0 && m_processor) {
                m_meta.latency = m_processor->getLatencySamples();
            }
        };
        m_componentHandler.onPerformEdit = [this](Steinberg::Vst::ParamID id,
                                                  Steinberg::Vst::ParamValue v) {
            recordGuiEdit(id, v);
        };
    }
    ~Vst3PluginInstance() override {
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
        /* 快扫种子是文件头启发式，不进加载路；深扫种子维持 B1「种子为准」。 */
        if (scanSeed && !scanSeed->fromQuickScan) seedMetadataFromScan(m_meta, *scanSeed);
        m_meta.path = path;
        m_meta.format = PluginFormat::VST3;

        std::string arch;
        std::string binaryPath = resolvePluginBundleBinary(path, ".vst3", &arch);
        if (binaryPath.empty()) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = "Invalid VST3 bundle or binary path";
            return false;
        }
        std::wstring wpath = utf8ToWide(binaryPath);
        // 位数判定与架构匹配（支持 64 位与 32 位双宿主）：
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
            m_meta.errorMessage = "Failed to load VST3 DLL: " +
                std::string(err && *err ? err : "unknown error");
            return false;
        }

        typedef Steinberg::IPluginFactory* (PLUGIN_API *GetFactoryFunc)();
        auto getFactory = reinterpret_cast<GetFactoryFunc>(
            platform::module_symbol(m_module, "GetPluginFactory"));
        if (!getFactory) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = "Missing GetPluginFactory export in VST3 binary";
            platform::module_release(m_module);
            return false;
        }

        // B3（2026-10-12）：插件对象的全部交互（GetPluginFactory、组件/控制器
        // 实例化与初始化、ConnectionPoint、状态同步）移入 VST3 plugin main
        // 线程。VST3 规范期望宿主在 main/UI 线程完成这些
        // 调用；JUCE 系插件（如 Auto-Tune EFX+）的 MessageManager 在首次触达
        // 时绑定该线程——旧结构里 initialize 在 caller、attached 在临时编辑器
        // 线程，attached 因此死等（编辑器白框），unload 又撞上挂死线程
        // （0xC0000374）。与 CLAP 侧重构同构。
        //
        // C1（2026-10-12）：泵线程按模块共享（ModulePumpThread）——同 DLL
        // 多槽挂载时两条线程会互斥 JUCE MessageManager 归属 → 死锁。按规范化
        // 二进制路径取得（必要时新建）共享泵；引用计数归零时线程才停。
        m_moduleKey = normalizeModuleKey(wpath);
        m_pump = ModulePumpThread::acquire(m_moduleKey);
        if (!m_pump || !m_pump->isReady()) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = "VST3 main thread failed to start";
            m_pump.reset();
            platform::module_release(m_module);
            return false;
        }

        std::string initErr;
        bool taskRan = m_pump->postTaskAndWait([&]() {
            if (!acquireEntrySession(initErr)) {
                return;
            }
            m_factory = getFactory();
            if (!m_factory) {
                initErr = "GetPluginFactory returned null";
                return;
            }

            Steinberg::int32 classCount = m_factory->countClasses();
            Steinberg::TUID targetCid = {};
            bool found = false;

            Steinberg::IPluginFactory2* factory2 = nullptr;
            Steinberg::IPluginFactory3* factory3 = nullptr;
            m_factory->queryInterface(Steinberg::IPluginFactory2::iid, reinterpret_cast<void**>(&factory2));
            // IPluginFactory3 曾在此缺失 —— 这正是 D2「FabFilter 加载后 vendor 为空」的根因：
            // 加载路只读 ASCII 的 classInfo/factory2，而 Unicode 类信息（factory3）拿不到，
            // 于是同一插件扫描得 'FabFilter'、加载后得 ''。
            m_factory->queryInterface(Steinberg::IPluginFactory3::iid, reinterpret_cast<void**>(&factory3));

            for (Steinberg::int32 i = 0; i < classCount; ++i) {
                PluginMetadata probe;
                if (!applyVstAudioEffectClass(probe, m_factory, factory2, factory3, i, wpath, path, false, &targetCid)) {
                    continue;
                }
                if (!pluginId.empty() && probe.id != pluginId) continue;

                // 与扫描路共用同一填充实现；seeded=true 时 scanSeed 已填的描述性字段
                // （name/vendor/version/category/bundleName）不会被覆盖，
                // 于是「扫描值 == 加载值」逐字段成立；id 例外，它是实例化身份键。
                applyVstAudioEffectClass(m_meta, m_factory, factory2, factory3, i, wpath, path, true);
                found = true;
                break;
            }

            if (factory3) factory3->release();
            if (factory2) factory2->release();

            if (!found) {
                initErr = "No compatible audio effect class (kVstAudioEffectClass) found in VST3";
                // PLG-42: release factory here; nulling alone leaked it
                // (caller cleanup only releases a non-null m_factory).
                m_factory->release();
                m_factory = nullptr;
                return;
            }

            // Create component instance
            AURADSP_DBG("[DBG VST3] createInstance targetCid on IComponent...");
            Steinberg::tresult res = m_factory->createInstance(
                targetCid,
                Steinberg::Vst::IComponent::iid.toTUID(),
                reinterpret_cast<void**>(&m_component)
            );
            AURADSP_DBG_S("[DBG VST3] createInstance res=" << res << " component=" << m_component);

            if (res != Steinberg::kResultOk || !m_component) {
                initErr = "Failed to create VST3 IComponent instance, res: " + std::to_string(res);
                return;
            }

            // Initialize component with host application context
            AURADSP_DBG("[DBG VST3] Initializing component with hostApp...");
            // PLG-42: initialize failure is fatal, not ignored.
            Steinberg::tresult compInitRes = m_component->initialize(&m_hostApp);
            if (compInitRes != Steinberg::kResultOk) {
                initErr = "VST3 component initialize failed, res: " +
                          std::to_string(compInitRes);
                m_component->release();
                m_component = nullptr;
                return;
            }

            // Query IAudioProcessor
            AURADSP_DBG("[DBG VST3] Querying IAudioProcessor...");
            res = m_component->queryInterface(
                Steinberg::Vst::IAudioProcessor::iid,
                reinterpret_cast<void**>(&m_processor)
            );
            AURADSP_DBG_S("[DBG VST3] Query IAudioProcessor res=" << res << " proc=" << m_processor);

            if (res != Steinberg::kResultOk || !m_processor) {
                initErr = "Failed to query VST3 IAudioProcessor interface";
                m_component->terminate();
                m_component->release();
                m_component = nullptr;
                return;
            }

            // Query IEditController
            AURADSP_DBG("[DBG VST3] Querying IEditController on component...");
            Steinberg::tresult cRes = m_component->queryInterface(
                Steinberg::Vst::IEditController::iid,
                reinterpret_cast<void**>(&m_controller)
            );
            AURADSP_DBG_S("[DBG VST3] Query IEditController cRes=" << cRes << " ctrl=" << m_controller);
            // PLG-41: single-component plugins expose IEditController on
            // the component object itself; remember that so load skips
            // self-connect and unload skips the second terminate().
            m_controllerIsComponent =
                (cRes == Steinberg::kResultOk && m_controller != nullptr);
            if (cRes != Steinberg::kResultOk || !m_controller) {
                Steinberg::TUID controllerCID;
                Steinberg::tresult cidRes = m_component->getControllerClassId(controllerCID);
                AURADSP_DBG_S("[DBG VST3] getControllerClassId res=" << cidRes);
                if (cidRes == Steinberg::kResultOk) {
                    AURADSP_DBG("[DBG VST3] Creating controller from separate CID...");
                    Steinberg::tresult instRes = m_factory->createInstance(
                        controllerCID,
                        Steinberg::Vst::IEditController::iid.toTUID(),
                        reinterpret_cast<void**>(&m_controller)
                    );
                    AURADSP_DBG_S("[DBG VST3] createInstance controller res=" << instRes << " ptr=" << m_controller);
                    if (m_controller) {
                        AURADSP_DBG("[DBG VST3] Initializing separate controller...");
                        Steinberg::tresult initRes = m_controller->initialize(&m_hostApp);
                        AURADSP_DBG_S("[DBG VST3] Controller initialize res=" << initRes);
                        if (initRes != Steinberg::kResultOk) {
                            // PLG-42: failed controller is dropped, audio
                            // path continues without an editor.
                            m_controller->release();
                            m_controller = nullptr;
                        }
                    }
                }
            }

            if (m_controller) {
                // 设置 ComponentHandler（Ozone 等宿主解耦插件强依赖 handler 才能创建 Editor）
                AURADSP_DBG("[DBG VST3] setComponentHandler...");
                m_controller->setComponentHandler(&m_componentHandler);

                // 连接 ConnectionPoint（Component 与 Controller 独立时建立互联通道）
                AURADSP_DBG("[DBG VST3] Connecting ConnectionPoints...");
                Steinberg::Vst::IConnectionPoint* compCP = nullptr;
                Steinberg::Vst::IConnectionPoint* ctrlCP = nullptr;
                Steinberg::tresult q1 = m_component->queryInterface(Steinberg::Vst::IConnectionPoint::iid.toTUID(), reinterpret_cast<void**>(&compCP));
                Steinberg::tresult q2 = m_controller->queryInterface(Steinberg::Vst::IConnectionPoint::iid.toTUID(), reinterpret_cast<void**>(&ctrlCP));
                AURADSP_DBG_S("[DBG VST3] compCP=" << compCP << " (q1=" << q1 << ") ctrlCP=" << ctrlCP << " (q2=" << q2 << ")");
                if (compCP && ctrlCP && !m_controllerIsComponent) {
                    AURADSP_DBG("[DBG VST3] calling safeConnect(compCP, ctrlCP)...");
                    auto safeConnect = [](Steinberg::Vst::IConnectionPoint* a, Steinberg::Vst::IConnectionPoint* b) -> int {
#if defined(_MSC_VER)
                        __try {
                            return (int)a->connect(b);
                        } __except (EXCEPTION_EXECUTE_HANDLER) {
                            return -999999;
                        }
#else
                        // 非 MSVC 无 SEH：C++ 异常兜底（与 POSIX
                        // module_pump 的 runTaskGuarded 同手法；
                        // 段错误级隔离由进程外宿主承担）。
                        try {
                            return (int)a->connect(b);
                        } catch (...) {
                            return -999999;
                        }
#endif
                    };
                    int c1 = safeConnect(compCP, ctrlCP);
                    AURADSP_DBG_S("[DBG VST3] safeConnect(compCP, ctrlCP) result=" << c1);
                    int c2 = safeConnect(ctrlCP, compCP);
                    AURADSP_DBG_S("[DBG VST3] safeConnect(ctrlCP, compCP) result=" << c2);
                }
                if (compCP) compCP->release();
                if (ctrlCP) ctrlCP->release();

                // 同步组件初始状态给控制器
                AURADSP_DBG("[DBG VST3] Syncing component state to controller...");
                Vst3MemoryStream stateStream;
                Steinberg::tresult sRes = m_component->getState(&stateStream);
                AURADSP_DBG_S("[DBG VST3] m_component->getState res=" << sRes << " bytes=" << stateStream.m_data.size());
                if (sRes == Steinberg::kResultOk) {
                    Steinberg::int64 seekRes = 0;
                    stateStream.seek(0, Steinberg::IBStream::kIBSeekSet, &seekRes);
                    Steinberg::tresult csRes = m_controller->setComponentState(&stateStream);
                    AURADSP_DBG_S("[DBG VST3] m_controller->setComponentState res=" << csRes);
                }
            }
        }, 30000);
        if (!taskRan || !initErr.empty()) {
            m_meta.isCompatible = false;
            m_meta.errorMessage = taskRan ? initErr : "VST3 main thread task timeout during load";
            if (!taskRan) {
                // 泵线程挂死于 init —— 隔离（放弃释放）而非 detach 后继续用本
                // 对象：登记废弃，由 manager 把整个实例移入静态隔离区。
                // 此时绝不能 FreeLibrary（DLL 代码可能正被执行中），也不 reset
                // m_pump（挂死线程可能仍引用泵对象）。
                m_threadAbandoned.store(true, std::memory_order_release);
                return false;
            }
            if (m_factory) {
                m_factory->release();
                m_factory = nullptr;
            }
            // 入口会话释放：引用未归零时不得调 ExitDll（模块级调用，
            // 见 acquireEntrySession 注）。本路径旧实现就在调用线程直调
            // exit，会话归零时沿用同一线程口径。
            releaseEntrySession();
            // init 正常返回错误：线程健康，先释放共享泵引用再卸载模块。
            m_pump.reset();
            platform::module_release(m_module);
            return false;
        }

        m_isLoaded = true;
        m_meta.isCompatible = true;
        // hasEditor 探测（6beafb7）在此处调用 createView 有副作用：ConvologyXT
        // 会因此创建隐藏消息窗口线程，之后每次 load/unload 都叠加一条线程，
        // 第 ~14 轮重载时该线程访问已销毁的临界区 → 0xC0000005
        // （2026-11-05 test_cross_system_verify 50 轮用例实测）。VST3 没有
        // 非侵入的编辑器能力查询手段，先保持默认 true（旧行为）；准确探测
        // 应放到隔离扫描宿主进程里做，崩溃也不会污染引擎。
        m_meta.hasEditor = true;
        return true;
    }

    // 模块级入口会话（见 module_entry_session.h 的定罪记录）：InitDll/
    // ExitDll（POSIX 为 ModuleEntry/ModuleExit）是模块装载级调用——
    // 首个存活实例 init、最后一个实例 exit，绝不能按实例配对（与 CLAP
    // entry 的 init/deinit 同病：exit 后工厂作废，同模块后续加载全灭）。
    // acquire 在 load 泵任务内调用；release 在 unload 销毁任务内调用，
    // 加载失败时在调用方清理路径调用（旧实现本就在该路径直调 exit，
    // 线程口径不变）。
    bool acquireEntrySession(std::string& err) {
        auto session = moduleEntrySessions().acquire(
            m_moduleKey, static_cast<const void*>(platform::module_handle(m_module)));
        std::lock_guard<std::mutex> lock(session->mutex);
        if (!session->initialized) {
#if defined(_WIN32)
            typedef bool (PLUGIN_API *InitDllFunc)();
            auto initDll = reinterpret_cast<InitDllFunc>(
                platform::module_symbol(m_module, "InitDll"));
            if (initDll && !initDll()) {
                err = "InitDll returned false";
                return false;
            }
#elif !defined(__APPLE__)
            typedef bool (*ModuleEntryFunc)(void*);
            auto moduleEntry = reinterpret_cast<ModuleEntryFunc>(
                platform::module_symbol(m_module, "ModuleEntry"));
            if (moduleEntry && !moduleEntry(platform::module_handle(m_module))) {
                err = "ModuleEntry returned false";
                return false;
            }
#endif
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
            callModuleExit();
            session->initialized = false;
        }
    }

    void callModuleExit() {
#if defined(_WIN32)
        typedef bool (PLUGIN_API *ExitDllFunc)();
        auto exitDll = reinterpret_cast<ExitDllFunc>(
            platform::module_symbol(m_module, "ExitDll"));
        if (exitDll) exitDll();
#elif !defined(__APPLE__)
        typedef bool (*ModuleExitFunc)();
        auto moduleExit = reinterpret_cast<ModuleExitFunc>(
            platform::module_symbol(m_module, "ModuleExit"));
        if (moduleExit) moduleExit();
#endif
    }

    void unload() override {
        // abandoned 守卫必须最先执行：泵线程（或旧编辑器线程）挂死后仍卡在
        // 插件代码里，此处的 terminate/release/FreeLibrary 都会撞上它
        // （FreeLibrary 卸载正在执行的 DLL = 0xC0000374 堆损坏）。整体跳过
        // 销毁，manager 据 abandoned() 把实例移入静态隔离区（可控泄漏换
        // 不可控崩溃）。
        if (m_threadAbandoned.load(std::memory_order_acquire)) {
            AURADSP_WARN("[DBG VST3 unload] WARNING: main thread abandoned; skipping all teardown (quarantine)");
            m_isLoaded = false;
            return;
        }
        if (m_isLoaded) {
            closeEditor();
            deactivate();

            // 插件对象销毁在 plugin main 线程执行（与创建同线程）。
            AURADSP_DBG("[DBG VST3 unload] destroying plugin objects on main thread");
            bool destroyed = m_pump->postTaskAndWait([&]() {
                if (m_controller && m_component && !m_controllerIsComponent) {
                    Steinberg::Vst::IConnectionPoint* compCP = nullptr;
                    Steinberg::Vst::IConnectionPoint* ctrlCP = nullptr;
                    m_component->queryInterface(Steinberg::Vst::IConnectionPoint::iid, reinterpret_cast<void**>(&compCP));
                    m_controller->queryInterface(Steinberg::Vst::IConnectionPoint::iid, reinterpret_cast<void**>(&ctrlCP));
                    if (compCP && ctrlCP) {
                        compCP->disconnect(ctrlCP);
                        ctrlCP->disconnect(compCP);
                    }
                    if (compCP) compCP->release();
                    if (ctrlCP) ctrlCP->release();
                    m_controller->setComponentHandler(nullptr);
                }

                if (m_controller) {
                    // PLG-41: same object as component -> terminate once
                    // (below, as component); only drop the QI reference.
                    if (!m_controllerIsComponent) m_controller->terminate();
                    m_controller->release();
                    m_controller = nullptr;
                    m_controllerIsComponent = false;
                }
                if (m_processor) {
                    m_processor->release();
                    m_processor = nullptr;
                }
                if (m_component) {
                    m_component->terminate();
                    m_component->release();
                    m_component = nullptr;
                }
                if (m_factory) {
                    m_factory->release();
                    m_factory = nullptr;
                }
                releaseEntrySession();
            }, 3000);
            if (!destroyed) {
                AURADSP_WARN("[DBG VST3 unload] WARNING: main thread unresponsive; quarantining instance");
                m_threadAbandoned.store(true, std::memory_order_release);
                return;   // manager 据此把实例移入静态隔离区（泄漏而非 UAF）
            }
            m_isLoaded = false;
        }
        // C1：释放共享泵引用（最后一实例时 PumpDeleter 停线程）。必须先于
        // FreeLibrary——确保卸载 DLL 时其中代码已无人执行。
        m_pump.reset();
        if (m_module) {
            platform::module_release(m_module);
        }
        // F1：回收本插件登记过的 DLL 搜索目录（AddDllDirectory 的 cookie）。
        // 放在 FreeLibrary 之后：目录只影响后续 LoadLibrary 解析，此时插件
        // 已卸载，不会再懒加载依赖。abandoned 路径在上面提前 return（隔离
        // 语义下不差这几个目录，且此刻动 Win32 状态无意义）。
        releaseDllDirs();
        m_isLoaded = false;
    }

    bool activate(double sampleRate, uint32_t maxBlockSize) override {
        // PLG-39: lifecycle on the pump (plugin main) thread, same as
        // bypass switching; first activate used to run on the caller.
        if (m_pump && m_pump->isReady() && !m_pump->isPumpThread()) {
            bool ok = false;
            bool ran = m_pump->postTaskAndWait(
                [&]() { ok = activateImpl(sampleRate, maxBlockSize); }, 20000);
            if (!ran) m_threadAbandoned.store(true, std::memory_order_release);
            return ran && ok;
        }
        return activateImpl(sampleRate, maxBlockSize);
    }

    bool activateImpl(double sampleRate, uint32_t maxBlockSize) {
        if (!m_isLoaded || !m_processor || !m_component) return false;
        if (m_isActive.load(std::memory_order_acquire)) deactivate();

        m_sampleRate = sampleRate;
        m_maxBlockSize = maxBlockSize;

        int32_t numInBusses = m_component->getBusCount(Steinberg::Vst::kAudio, Steinberg::Vst::kInput);
        int32_t numOutBusses = m_component->getBusCount(Steinberg::Vst::kAudio, Steinberg::Vst::kOutput);
        // PLG-48: clamp absurd bus counts (allocation bound) and never
        // fabricate an output bus the plugin does not have.
        if (numInBusses < 0) numInBusses = 0;
        if (numInBusses > 32) numInBusses = 32;
        if (numOutBusses > 32) numOutBusses = 32;
        if (numOutBusses <= 0) return false;
        m_numInputBusses = numInBusses;
        m_numOutputBusses = numOutBusses;
        std::vector<uint8_t> inDefault(static_cast<size_t>(numInBusses), 0);
        std::vector<uint8_t> inCV(static_cast<size_t>(numInBusses), 0);
        std::vector<uint8_t> outCV(static_cast<size_t>(numOutBusses), 0);
        m_mainInBus = 0;
        m_mainOutBus = 0;
        for (int32_t i = 0; i < numInBusses; ++i) {
            Steinberg::Vst::BusInfo bi = {};
            if (m_component->getBusInfo(Steinberg::Vst::kAudio, Steinberg::Vst::kInput, i, bi) ==
                Steinberg::kResultOk) {
                inDefault[i] = (bi.flags & Steinberg::Vst::BusInfo::kDefaultActive) ? 1 : 0;
                inCV[i] = (bi.flags & Steinberg::Vst::BusInfo::kIsControlVoltage) ? 1 : 0;
                if (bi.busType == Steinberg::Vst::kMain) m_mainInBus = i;
            }
        }
        for (int32_t i = 0; i < numOutBusses; ++i) {
            Steinberg::Vst::BusInfo bi = {};
            if (m_component->getBusInfo(Steinberg::Vst::kAudio, Steinberg::Vst::kOutput, i, bi) ==
                Steinberg::kResultOk) {
                outCV[i] = (bi.flags & Steinberg::Vst::BusInfo::kIsControlVoltage) ? 1 : 0;
                if (bi.busType == Steinberg::Vst::kMain) m_mainOutBus = i;
            }
        }
        /* process 在 RT 线程禁止堆分配：总线数在 activate 后不变，
         * 这里一次性分配，process 只填充/复用。 */
        m_inBusses.assign(static_cast<size_t>(numInBusses),
                          Steinberg::Vst::AudioBusBuffers{});
        m_outBusses.assign(static_cast<size_t>(numOutBusses),
                           Steinberg::Vst::AudioBusBuffers{});
        m_inBusChannels.assign(static_cast<size_t>(numInBusses), 0);
        m_outBusChannels.assign(static_cast<size_t>(numOutBusses), 0);
        m_inBusActive.assign(static_cast<size_t>(numInBusses), 0);
        m_outBusActive.assign(static_cast<size_t>(numOutBusses), 0);
        m_auxInBuffers.assign(static_cast<size_t>(numInBusses), {});
        m_auxInPtrs.assign(static_cast<size_t>(numInBusses), {});
        m_auxOutBuffers.assign(static_cast<size_t>(numOutBusses), {});
        m_auxOutPtrs.assign(static_cast<size_t>(numOutBusses), {});

        std::vector<Steinberg::Vst::SpeakerArrangement> inArrs(
            static_cast<size_t>(numInBusses), Steinberg::Vst::SpeakerArr::kStereo);
        std::vector<Steinberg::Vst::SpeakerArrangement> outArrs(
            static_cast<size_t>(numOutBusses), Steinberg::Vst::SpeakerArr::kStereo);

        for (int32_t i = 0; i < numInBusses; ++i) {
            Steinberg::Vst::SpeakerArrangement cur = Steinberg::Vst::SpeakerArr::kStereo;
            if (m_processor->getBusArrangement(Steinberg::Vst::kInput, i, cur) == Steinberg::kResultOk &&
                cur != 0) {
                inArrs[i] = cur;
            }
        }
        for (int32_t i = 0; i < numOutBusses; ++i) {
            Steinberg::Vst::SpeakerArrangement cur = Steinberg::Vst::SpeakerArr::kStereo;
            if (m_processor->getBusArrangement(Steinberg::Vst::kOutput, i, cur) == Steinberg::kResultOk &&
                cur != 0) {
                outArrs[i] = cur;
            }
        }

        const std::vector<Steinberg::Vst::SpeakerArrangement> defaultInArrs = inArrs;
        const std::vector<Steinberg::Vst::SpeakerArrangement> defaultOutArrs = outArrs;
        const Steinberg::Vst::SpeakerArrangement mainArr =
            arrangementForChannels(m_channelHint);
        if (numInBusses > 0) inArrs[m_mainInBus] = mainArr;
        if (numOutBusses > 0) outArrs[m_mainOutBus] = mainArr;

        Steinberg::tresult arrRes =
            m_processor->setBusArrangements(inArrs.data(), numInBusses, outArrs.data(), numOutBusses);
        if (arrRes != Steinberg::kResultOk) {
            inArrs = defaultInArrs;
            outArrs = defaultOutArrs;
            arrRes = m_processor->setBusArrangements(inArrs.data(), numInBusses,
                                                     outArrs.data(), numOutBusses);
        }

        // Setup processing (must be in disabled state, before activateBus/setActive)
        Steinberg::Vst::ProcessSetup setup = {};
        setup.processMode = Steinberg::Vst::kRealtime;
        setup.sampleRate = sampleRate;
        setup.maxSamplesPerBlock = maxBlockSize;
        setup.symbolicSampleSize = Steinberg::Vst::kSample32;

        if (m_processor->setupProcessing(setup) != Steinberg::kResultOk) {
            return false;
        }

        const Steinberg::tresult activeRes = m_component->setActive(true);
        if (activeRes != Steinberg::kResultOk) {
            return false;
        }

        for (int32_t i = 0; i < numInBusses; ++i) {
            const bool want = (i == m_mainInBus) || (inDefault[i] && !inCV[i]);
            const Steinberg::tresult r =
                m_component->activateBus(Steinberg::Vst::kAudio, Steinberg::Vst::kInput, i, want);
            m_inBusActive[i] = (want && r == Steinberg::kResultOk) ? 1 : 0;
        }
        for (int32_t i = 0; i < numOutBusses; ++i) {
            const bool want = (i == m_mainOutBus) || !outCV[i];
            const Steinberg::tresult r =
                m_component->activateBus(Steinberg::Vst::kAudio, Steinberg::Vst::kOutput, i, want);
            m_outBusActive[i] = (want && r == Steinberg::kResultOk) ? 1 : 0;
        }

        if (numInBusses > 0) {
            Steinberg::Vst::SpeakerArrangement finalIn = Steinberg::Vst::SpeakerArr::kStereo;
            if (m_processor->getBusArrangement(Steinberg::Vst::kInput, m_mainInBus, finalIn) == Steinberg::kResultOk) {
                m_inChannels = Steinberg::Vst::SpeakerArr::getChannelCount(finalIn);
            } else {
                m_inChannels = 2;
            }
            if (m_inChannels < 1) m_inChannels = 1;
            if (m_inChannels > auradsp::limits::kBusChannelsInt) {
                m_inChannels = auradsp::limits::kBusChannelsInt;
            }
            m_inBusChannels[m_mainInBus] = m_inChannels;
        } else {
            m_inChannels = 0;
        }
        for (int32_t i = 0; i < numInBusses; ++i) {
            if (i == m_mainInBus || !m_inBusActive[i]) continue;
            Steinberg::Vst::SpeakerArrangement arr = Steinberg::Vst::SpeakerArr::kStereo;
            int32_t ch = 2;
            if (m_processor->getBusArrangement(Steinberg::Vst::kInput, i, arr) == Steinberg::kResultOk) {
                ch = Steinberg::Vst::SpeakerArr::getChannelCount(arr);
            }
            if (ch < 0) ch = 0;
            if (ch > 16) ch = 16;
            m_inBusChannels[i] = ch;
        }

        Steinberg::Vst::SpeakerArrangement finalOut = Steinberg::Vst::SpeakerArr::kStereo;
        if (m_processor->getBusArrangement(Steinberg::Vst::kOutput, m_mainOutBus, finalOut) == Steinberg::kResultOk) {
            m_outChannels = Steinberg::Vst::SpeakerArr::getChannelCount(finalOut);
        } else {
            m_outChannels = 2;
        }
        if (m_outChannels < 1) m_outChannels = 1;
        if (m_outChannels > auradsp::limits::kBusChannelsInt) {
            m_outChannels = auradsp::limits::kBusChannelsInt;
        }
        m_outBusChannels[m_mainOutBus] = m_outChannels;
        for (int32_t i = 0; i < numOutBusses; ++i) {
            if (i == m_mainOutBus || !m_outBusActive[i]) continue;
            Steinberg::Vst::SpeakerArrangement arr = Steinberg::Vst::SpeakerArr::kStereo;
            int32_t ch = 2;
            if (m_processor->getBusArrangement(Steinberg::Vst::kOutput, i, arr) == Steinberg::kResultOk) {
                ch = Steinberg::Vst::SpeakerArr::getChannelCount(arr);
            }
            if (ch < 0) ch = 0;
            if (ch > 16) ch = 16;
            m_outBusChannels[i] = ch;
        }

        for (int32_t i = 0; i < numInBusses; ++i) {
            if (i == m_mainInBus) continue;
            const int32_t ch = m_inBusChannels[i];
            if (ch <= 0) continue;
            m_auxInBuffers[i].assign(static_cast<size_t>(ch),
                                     std::vector<float>(maxBlockSize, 0.0f));
            m_auxInPtrs[i].resize(static_cast<size_t>(ch));
            for (int32_t c = 0; c < ch; ++c) m_auxInPtrs[i][c] = m_auxInBuffers[i][c].data();
        }
        for (int32_t i = 0; i < numOutBusses; ++i) {
            if (i == m_mainOutBus) continue;
            const int32_t ch = m_outBusChannels[i];
            if (ch <= 0) continue;
            m_auxOutBuffers[i].assign(static_cast<size_t>(ch),
                                      std::vector<float>(maxBlockSize, 0.0f));
            m_auxOutPtrs[i].resize(static_cast<size_t>(ch));
            for (int32_t c = 0; c < ch; ++c) m_auxOutPtrs[i][c] = m_auxOutBuffers[i][c].data();
        }

        m_busInfo = PluginBusInfo{};
        m_busInfo.inputBuses = numInBusses;
        m_busInfo.outputBuses = numOutBusses;
        m_busInfo.mainInChannels = m_inChannels;
        m_busInfo.mainOutChannels = m_outChannels;
        for (int32_t i = 0; i < numInBusses; ++i) {
            if (i != m_mainInBus && m_inBusActive[i] && m_inBusChannels[i] > 0) ++m_busInfo.auxInputBuses;
        }
        for (int32_t i = 0; i < numOutBusses; ++i) {
            if (i != m_mainOutBus && m_outBusActive[i] && m_outBusChannels[i] > 0) ++m_busInfo.auxOutputBuses;
        }

        // setProcessing 返回值语义（VST3）：
        //   kResultOk        — 插件已进入处理态；
        //   kNotImplemented  — 插件未实现该可选方法。iZotope Ozone 12 / RX 12 的
        //                      VST3 wrapper 恒返回 kNotImplemented（0x80004001），
        //                      但 process() 音频正常流动（2026-10-21 最小宿主
        //                      izoprobe 实测：Equalizer 对 1kHz 正弦精确直通，
        //                      Bass Control/Maximizer/RX 模块输出正常衰减信号）。
        //                      该返回值与 activate 序列、宿主名、编辑器时序、
        //                      COM 单元、线程亲和均无关。重构前（M1/2445f86）
        //                      引擎忽略此返回值，插件可用；重构将其致命化后
        //                      iZotope 全系 activate 失败。故 kNotImplemented
        //                      必须容忍（记录警告），否则保持致命失败。
        const Steinberg::tresult procRes = m_processor->setProcessing(true);
        if (procRes != Steinberg::kResultOk && procRes != Steinberg::kNotImplemented) {
            AURADSP_WARN_S("VST3 setProcessing(true) failed: res=0x" << std::hex
                           << static_cast<uint64_t>(static_cast<uint32_t>(procRes)) << std::dec);
            m_component->setActive(false);
            // F-2：激活失败 = 生命周期处停态（否则后续 setBypass(false)
            // 会因「已应用态==请求态」跳过激活，插件永久直通）。
            m_lifecycleBypassed.store(true, std::memory_order_release);
            return false;
        }
        if (procRes == Steinberg::kNotImplemented) {
            AURADSP_WARN("VST3 setProcessing(true) returned kNotImplemented; continuing "
                         "(plugin may still process audio, e.g. iZotope Ozone/RX 12 wrappers)");
        }

        (void)arrRes;
        m_meta.latency = m_processor->getLatencySamples();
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
        if (m_isActive.load(std::memory_order_acquire)) {
            if (m_processor) m_processor->setProcessing(false);
            if (m_component) m_component->setActive(false);
            m_isActive.store(false, std::memory_order_release);
            m_lifecycleBypassed.store(true, std::memory_order_release);
        }
    }

    /* GUI 编辑记账（插件 GUI 线程经 IComponentHandler::performEdit 调用，
     * 2026-12-09）：VST3 契约里 GUI 改参必须由宿主记录并经 process() 的
     * inputParameterChanges 回灌处理器——旧 performEdit 是空桩，编辑全被
     * 丢弃，旋钮拧了听感不变（用户实测）。开放寻址小表 + seqlock，同 id
     * 后写覆盖先写（手势合并），全程无堆分配。 */
    void recordGuiEdit(Steinberg::Vst::ParamID id, Steinberg::Vst::ParamValue v,
                       bool broadcast = true) {
        const uint32_t key = id + 1;  // 0 = 空槽哨兵
        if (key == 0) return;         // ParamID 溢出哨兵位，不记
        const size_t home = (static_cast<size_t>(id) * 2654435761u >> 8) &
                            (kGuiEditSlots - 1);
        for (size_t i = 0; i < kGuiEditSlots; ++i) {
            auto& s = m_guiEdits[(home + i) & (kGuiEditSlots - 1)];
            uint32_t cur = s.key.load(std::memory_order_acquire);
            if (cur == key) {
                s.seq.fetch_add(1, std::memory_order_acq_rel);
                s.value.store(v, std::memory_order_release);
                s.seq.fetch_add(1, std::memory_order_release);
                m_guiEditsPending.store(true, std::memory_order_release);
                if (broadcast)
                    pluginParamSyncBroadcast(this, (uint32_t)id, (double)v);
                return;
            }
            if (cur == 0) {
                uint32_t expected = 0;
                if (s.key.compare_exchange_strong(expected, key,
                                                  std::memory_order_acq_rel)) {
                    s.seq.fetch_add(1, std::memory_order_acq_rel);
                    s.value.store(v, std::memory_order_release);
                    s.seq.fetch_add(1, std::memory_order_release);
                    m_guiEditsPending.store(true, std::memory_order_release);
                    if (broadcast)
                        pluginParamSyncBroadcast(this, (uint32_t)id, (double)v);
                    return;
                }
                if (expected == key) continue;  // 竞态下同 id 已落槽，重走覆盖支
            }
        }
        // 表满（256 个不同参数同时在途）丢弃本次：超人类手势上限。
    }

    /* 跨实例联动（VB 多组引擎）：源实例 GUI 改参转发到本实例。
     * 处理器侧入队走 recordGuiEdit；控制器侧状态在泵线程异步补写
     * setParamNormalized，保证后续打开编辑器/保存预设看到新值。 */
    void applyExternalParamEdit(uint32_t paramId, double value) override {
        const Steinberg::Vst::ParamID id = static_cast<Steinberg::Vst::ParamID>(paramId);
        const Steinberg::Vst::ParamValue v = static_cast<Steinberg::Vst::ParamValue>(value);
        recordGuiEdit(id, v, false);
        queueControllerEdit(id, v);
    }

    void queueControllerEdit(Steinberg::Vst::ParamID id,
                             Steinberg::Vst::ParamValue v) {
        {
            std::lock_guard<std::mutex> lk(m_ctrlEditMutex);
            bool replaced = false;
            for (auto& e : m_ctrlEdits) {
                if (e.first == id) {
                    e.second = v;
                    replaced = true;
                    break;
                }
            }
            if (!replaced) {
                if (m_ctrlEdits.size() >= kGuiEditSlots) return;
                m_ctrlEdits.emplace_back(id, v);
            }
        }
        if (m_controller && m_pump && m_pump->isReady() &&
            !m_pump->isPumpThread() &&
            !m_ctrlSyncScheduled.exchange(true, std::memory_order_acq_rel)) {
            if (!m_pump->postTask([this]() {
                    m_ctrlSyncScheduled.store(false, std::memory_order_release);
                    applyControllerEditsOnPumpThread();
                })) {
                m_ctrlSyncScheduled.store(false, std::memory_order_release);
            }
        }
    }

    void applyControllerEditsOnPumpThread() {
        std::vector<std::pair<Steinberg::Vst::ParamID, Steinberg::Vst::ParamValue>> edits;
        {
            std::lock_guard<std::mutex> lk(m_ctrlEditMutex);
            edits.swap(m_ctrlEdits);
        }
        if (!m_controller) return;
        for (const auto& e : edits) {
            m_controller->setParamNormalized(e.first, e.second);
        }
    }

    /* process() 内消费（音频线程）：待回灌编辑组装进复用的
     * m_paramChanges。返回非空 = 本块带参数变更下发。 */
    Steinberg::Vst::IParameterChanges* drainGuiEdits() {
        if (!m_guiEditsPending.load(std::memory_order_acquire)) return nullptr;
        m_paramChanges.reset();
        bool any = false;
        bool leftPending = false;
        for (size_t i = 0; i < kGuiEditSlots; ++i) {
            auto& s = m_guiEdits[i];
            const uint32_t k = s.key.load(std::memory_order_acquire);
            if (k == 0) continue;
            const uint64_t s1 = s.seq.load(std::memory_order_acquire);
            if (s1 & 1) { leftPending = true; continue; }
            const double v = s.value.load(std::memory_order_acquire);
            if (s.seq.load(std::memory_order_acquire) != s1) {
                leftPending = true;
                continue;
            }
            if (m_paramChanges.add(k - 1, v)) {
                any = true;
                // PLG-40: clear only if no writer interleaved since the
                // seq snapshot; otherwise the newer gesture value must
                // survive for the next block instead of being erased.
                uint64_t expected = s1;
                if (s.seq.compare_exchange_strong(
                        expected, s1 + 1, std::memory_order_acq_rel)) {
                    s.key.store(0, std::memory_order_release);
                    s.seq.store(s1 + 2, std::memory_order_release);
                } else {
                    leftPending = true;
                }
            } else {
                leftPending = true;  // 队列满，下块继续
            }
        }
        if (!leftPending) {
            // PLG-40: rescan instead of blind store(false) -- a writer
            // may have recorded a fresh edit during the drain.
            bool anyKey = false;
            for (size_t i = 0; i < kGuiEditSlots; ++i) {
                if (m_guiEdits[i].key.load(std::memory_order_acquire) != 0) {
                    anyKey = true;
                    break;
                }
            }
            m_guiEditsPending.store(anyKey, std::memory_order_release);
        }
        return any ? static_cast<Steinberg::Vst::IParameterChanges*>(&m_paramChanges)
                   : nullptr;
    }

    /* 影子/停播实例的编辑冲刷（2026-12-09）：编辑器隔离的影子实例没有
     * 音频流驱动 process()，GUI 编辑永远停在待回灌表里，getState 存的
     * 仍是旧值——回同步主实例后听感无变化（用户实测「旋钮无效」一支）。
     * savePreset 前若本实例已 >250ms 没被外部 process() 驱动（影子恒
     * 满足；主实例音频运行中恒不满足），就地以静音块跑两块 process()
     * 把编辑灌进组件状态。仅在泵线程的 savePreset 任务内调用，与
     * getState 同任务串行。 */
    void flushGuiEditsIfIdle() {
        if (!m_guiEditsPending.load(std::memory_order_acquire)) return;
        const int64_t last = m_lastProcessMs.load(std::memory_order_acquire);
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        if (last != 0 && nowMs - last < 250) return;
        if (!m_isActive.load(std::memory_order_acquire) || !m_processor) return;
        // PLG-40: mutual exclusion with a concurrent process() instead of
        // relying on the 250ms heuristic alone.
        if (m_inPluginProcess.load(std::memory_order_acquire)) return;
        const uint32_t frames = m_maxBlockSize > 0 ? m_maxBlockSize : 512;
        std::vector<float> zeros(frames, 0.0f);
        std::vector<float*> inPtrs;
        std::vector<float*> outPtrs;
        std::vector<std::vector<float>> outStore;
        const int32_t inCh = (std::max)(m_inChannels, static_cast<int32_t>(1));
        const int32_t outCh = (std::max)(m_outChannels, static_cast<int32_t>(1));
        for (int32_t c = 0; c < inCh; ++c) inPtrs.push_back(zeros.data());
        outStore.assign(static_cast<size_t>(outCh),
                        std::vector<float>(frames, 0.0f));
        for (auto& buf : outStore) outPtrs.push_back(buf.data());
        process(inPtrs.data(), outPtrs.data(), frames);
        process(inPtrs.data(), outPtrs.data(), frames);
    }

    void process(float* const* inChannels, float* const* outChannels, uint32_t numFrames) override {
        if (numFrames == 0) return;
        if (!outChannels || !outChannels[0]) return;
        if (m_inChannels > 0 && (!inChannels || !inChannels[0])) return;

        const int32_t nc = m_inChannels;
        for (int32_t ch = 1; ch < nc; ++ch) if (!inChannels[ch]) return;

        // F-2：m_bypassed 是请求态（控制线程写），m_lifecycleBypassed 是
        // 已应用态（泵线程切完生命周期后发布）。两者不一致 = 切换在途，
        // 本块直通——绝不在插件尚处 setActive(false) 停态时调其 process()。
        if (!m_isActive.load(std::memory_order_acquire) || !m_processor ||
            m_bypassed.load(std::memory_order_acquire) ||
            m_lifecycleBypassed.load(std::memory_order_acquire)) {
            if (inChannels != outChannels && inChannels) {
                const int32_t copyChannels =
                    (std::min)(m_inChannels, m_outChannels);
                for (int32_t ch = 0; ch < copyChannels; ++ch) {
                    if (inChannels[ch] && outChannels[ch]) {
                        std::memcpy(outChannels[ch], inChannels[ch],
                                    numFrames * sizeof(float));
                    }
                }
            }
            return;
        }

        for (int32_t b = 0; b < m_numInputBusses; ++b) {
            auto& bus = m_inBusses[b];
            bus.silenceFlags = 0;
            if (!m_inBusActive[b] || m_inBusChannels[b] <= 0 ||
                (b != m_mainInBus && m_auxInPtrs[b].empty())) {
                bus.numChannels = 0;
                bus.channelBuffers32 = nullptr;
                continue;
            }
            if (b == m_mainInBus) {
                bus.numChannels = m_inChannels;
                bus.channelBuffers32 = (Steinberg::Vst::Sample32**)inChannels;
            } else {
                for (auto& chBuf : m_auxInBuffers[b]) {
                    std::fill_n(chBuf.begin(),
                                std::min<size_t>(numFrames, chBuf.size()), 0.0f);
                }
                bus.numChannels = m_inBusChannels[b];
                bus.channelBuffers32 = m_auxInPtrs[b].data();
            }
        }

        for (int32_t b = 0; b < m_numOutputBusses; ++b) {
            auto& bus = m_outBusses[b];
            bus.silenceFlags = 0;
            if (!m_outBusActive[b] || m_outBusChannels[b] <= 0 ||
                (b != m_mainOutBus && m_auxOutPtrs[b].empty())) {
                bus.numChannels = 0;
                bus.channelBuffers32 = nullptr;
                continue;
            }
            if (b == m_mainOutBus) {
                bus.numChannels = m_outChannels;
                bus.channelBuffers32 = (Steinberg::Vst::Sample32**)outChannels;
            } else {
                bus.numChannels = m_outBusChannels[b];
                bus.channelBuffers32 = m_auxOutPtrs[b].data();
            }
        }

        static_assert(
            transport::kVst3Playing == Steinberg::Vst::ProcessContext::kPlaying &&
            transport::kVst3SystemTimeValid == Steinberg::Vst::ProcessContext::kSystemTimeValid &&
            transport::kVst3TempoValid == Steinberg::Vst::ProcessContext::kTempoValid &&
            transport::kVst3TimeSigValid == Steinberg::Vst::ProcessContext::kTimeSigValid &&
            transport::kVst3ContTimeValid == Steinberg::Vst::ProcessContext::kContTimeValid,
            "transport_clock VST3 flags drifted from SDK");
        Steinberg::Vst::ProcessContext context = {};
        // PLG-77（2026-12-28）：自由运行宿主无音乐位置/小节/循环，
        // 只声明播放态、连续采样时间轴、系统时间与固定 120/4-4 事实。
        context.state = transport::kVst3Flags;
        context.sampleRate = m_sampleRate;
        context.tempo = 120.0;
        context.timeSigNumerator = 4;
        context.timeSigDenominator = 4;
        // 连续时间轴推进：同步类/动画类插件依赖（与官方 hosting 参考实现的
        // AudioClient::preprocess 行为一致）。
        context.continousTimeSamples = m_continuousTimeSamples;
        context.projectTimeSamples = m_continuousTimeSamples;
        {
            /* [审查 L10 2026-11-25] systemTime 改时间轴推算：每 512 块
             * 向 OS 时钟重同步一次，其余块按采样数推进（100ns 单位），
             * 不再每块一次系统调用进 RT 路径；推算值块间单调递增。 */
            if (m_blocksSinceTimeSync == 0) {
                FILETIME ft = {};
                GetSystemTimeAsFileTime(&ft);
                m_systemTime100ns = (static_cast<int64_t>(ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
            }
            if (++m_blocksSinceTimeSync >= 512) m_blocksSinceTimeSync = 0;
            context.systemTime = m_systemTime100ns;
            if (m_sampleRate > 0.0) {
                m_systemTime100ns += static_cast<int64_t>(
                    static_cast<double>(numFrames) * 10000000.0 / m_sampleRate + 0.5);
            }
        }
        m_continuousTimeSamples += numFrames;

        // 外部驱动时间戳（savePreset 冲刷判据：影子实例永不被驱动）。
        m_lastProcessMs.store(
            std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now().time_since_epoch()).count(),
            std::memory_order_relaxed);
        // GUI 编辑回灌（2026-12-09）：performEdit 记账的参数变更随本块
        // 下发处理器——此前恒传 nullptr，旋钮编辑永不进 DSP。
        Steinberg::Vst::IParameterChanges* guiChanges = drainGuiEdits();

        Steinberg::Vst::ProcessData data = {};
        data.processMode = Steinberg::Vst::kRealtime;
        data.symbolicSampleSize = Steinberg::Vst::kSample32;
        data.numSamples = numFrames;
        data.inputs = m_inBusses.data();
        data.numInputs = m_numInputBusses;
        data.outputs = m_outBusses.data();
        data.numOutputs = m_numOutputBusses;
        data.inputParameterChanges = guiChanges;
        m_outParamChanges.reset();
        data.outputParameterChanges = &m_outParamChanges;
        data.inputEvents = nullptr;
        data.outputEvents = nullptr;
        data.processContext = &context;

        m_inPluginProcess.store(true, std::memory_order_release);
        Steinberg::tresult res = m_processor->process(data);
        m_inPluginProcess.store(false, std::memory_order_release);
        if (res != Steinberg::kResultOk && res != Steinberg::kResultFalse && res < 0) {
            // 插件 process 报错：请求旁路（只写请求态）。生命周期切换
            // 绝不在音频线程做（F-2）——用户下次切换旁路时由泵线程补齐，
            // 期间本槽直通（m_bypassed 门控）。
            m_bypassed.store(true, std::memory_order_release);
        } else if (m_outChannels == 1 && outChannels[0] && outChannels[1]) {
            // 单声道插件：铺回 L/R，否则右声道会残留上一块数据。
            std::memcpy(outChannels[1], outChannels[0], numFrames * sizeof(float));
        }
    }

    bool isLoaded() const override { return m_isLoaded; }
    bool isBypassed() const override { return m_bypassed.load(std::memory_order_acquire); }

    // F-2 常量：在途 process 退出等待上界（正常一块 ~2.7ms，2s 防御极端
    // 长块）；泵任务有界等待（重新 activate 重插件 ~1-2s，10s 留余量）。
    static constexpr int kBypassInFlightWaitMs = 2000;
    static constexpr DWORD kBypassSwitchTimeoutMs = 10000;

    void setBypass(bool bypass) override {
        m_bypassed.store(bypass, std::memory_order_release);
        // 真旁路（2026-10-22，二次加强）：setProcessing + setActive 双管。
        // 仅 setProcessing(false) 时 Ozone 级插件的内部分析线程仍可能
        // 持续跑（用户实测残余卡顿）；setActive(false) 是 VST3 规范的
        // 「停用」——释放处理资源/停内部线程。代价：重新 activate 大插件
        // 1-2s（用户取消旁路时一次），换旁路期彻底安静。
        // iZotope 恒返 kNotImplemented 但实际生效（E11），失败容忍。
        //
        // F-2（2026-10-23）：生命周期切换挪到 plugin main 线程（泵线程）——
        // 此处曾直接在控制线程调 setActive，与音频线程的 process() 并发，
        // 违反 VST3 规范（崩溃/越界 + 一块撕裂风险）。现在：
        //   1) 只写原子请求态（上一步）；
        //   2) 链层 bypass 原子已先翻转（PluginHostManager::setBypassSlot
        //      先 store 再调本函数），本槽此后不再进 process()；
        //   3) 泵任务等在途 process() 退出后执行 setActive/setProcessing。
        // 控制线程在 postTaskAndWait 上有界等待（重新 activate 重插件
        // 1-2s，与旧行为等长），音频线程全程不受阻塞。
        scheduleBypassLifecycle(bypass);
    }

    bool bypassApplied() const override {
        return m_lifecycleBypassed.load(std::memory_order_acquire) ==
               m_bypassed.load(std::memory_order_acquire);
    }

    // F-2：把生命周期切换投递到共享泵线程（同模块复用一条 main 线程，
    // 见 module_pump.h）。超时/泵死时不内联重放——任务可能仍在队列，
    // 双线程 setActive 比不切换更糟；链层已直通该槽，音频不受影响，
    // 插件生命周期留待泵恢复（与本仓库「泵死=功能降级、实例隔离」口径一致）。
    void scheduleBypassLifecycle(bool bypass) {
        auto apply = [this, bypass]() { applyBypassLifecycle(bypass); };
        if (m_pump && m_pump->isReady()) {
            (void)m_pump->postTaskAndWait(apply, kBypassSwitchTimeoutMs);
        } else {
            apply();   // 无泵（理论不可达——加载即建泵）：旧路径兜底
        }
    }

    // 仅在泵线程（或兜底的控制线程）执行：规范要求 setActive 不与
    // process 并发——先等在途 process() 退出（链层原子翻转后本槽最多
    // 还剩一个在途块，~2.7ms；上界 2s 防御极端长块）。
    void applyBypassLifecycle(bool bypass) {
        if (m_lifecycleBypassed.load(std::memory_order_acquire) == bypass) {
            return;   // 已在该态：幂等快返回（避免重复 setActive）
        }
        for (int i = 0; i < kBypassInFlightWaitMs &&
                        m_inPluginProcess.load(std::memory_order_acquire); ++i) {
            Sleep(1);
        }
        // PLG-39: in-flight process did not exit -- abort the switch and
        // keep the applied state (slot passes through meanwhile); the
        // next toggle retries. Never setActive under a running process.
        if (m_inPluginProcess.load(std::memory_order_acquire)) return;
        if (m_processor) {
            m_processor->setProcessing(!bypass);
        }
        if (m_component) {
            m_component->setActive(!bypass);
        }
        // VST3 setActive 无可靠成功信号（iZotope 恒 kNotImplemented 但生效，
        // E11），故以请求态发布；失败场景与旧实现风险等价。
        m_lifecycleBypassed.store(bypass, std::memory_order_release);
    }
    void setChannelHint(int channels) override {
        if (channels < 1) channels = 1;
        if (channels > auradsp::limits::kBusChannelsInt) {
            channels = auradsp::limits::kBusChannelsInt;
        }
        m_channelHint = channels;
    }
    uint32_t getLatency() const override { return m_meta.latency; }
    const PluginMetadata& getMetadata() const override { return m_meta; }
    PluginBusInfo busInfo() const override { return m_busInfo; }

    bool showEditor(const std::string& title = "") override {
        if (!m_isLoaded || !m_component) return false;
        m_editorTitle = title;
        acquireDllDirs(m_meta.path);
        if (m_editorOpen.load(std::memory_order_acquire) && m_editorHwnd && IsWindow(m_editorHwnd)) {
            ShowWindow(m_editorHwnd, SW_SHOW);
            // Z16：闪现置顶（SetForegroundWindow 跨进程常静默失败）。
            FlashEditorToFront(m_editorHwnd);
            return true;
        }
        if (!m_controller) {
            AURADSP_WARN("[DBG VST3 showEditor] m_controller is NULL!");
            return false;
        }
        if (!m_pump || !m_pump->isReady()) return false;
        // B3（2026-10-12）：GUI 交互全部在 VST3 plugin main 线程（C1 起为
        // 按模块共享的泵线程）执行——与组件 initialize 同线程，JUCE 系插件的
        // MessageManager 线程假设得以满足；旧结构里 attached 跑在临时编辑器
        // 线程（≠ initialize 线程），Auto-Tune EFX+ 等插件因此挂死（白框）。
        bool ok = false;
        bool done = m_pump->postTaskAndWait([&]() { ok = showEditorOnPumpThread(); }, 15000);
        if (!done) {
            AURADSP_WARN("[DBG VST3 showEditor] WARNING: show task timed out; abandoning instance");
            m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }
        return ok;
    }

    // showEditor 的实体（在 VST3 plugin main 线程内执行）。
    bool showEditorOnPumpThread() {
        applyControllerEditsOnPumpThread();
        Steinberg::IPlugView* view = m_controller->createView(Steinberg::Vst::ViewType::kEditor);
        AURADSP_DBG_S("[DBG VST3 showEditor] createView(kEditor) returned: " << view);
        if (!view) {
            view = m_controller->createView(nullptr);
            AURADSP_WARN_S("[DBG VST3 showEditor] createView(nullptr) returned: " << view);
        }
        if (!view) {
            view = m_controller->createView("Editor");
            AURADSP_DBG_S("[DBG VST3 showEditor] createView(\"Editor\") returned: " << view);
        }
        if (!view) {
            // Check if controller or component itself is IPlugView
            Steinberg::IPlugView* pv = nullptr;
            if (m_controller->queryInterface(Steinberg::IPlugView::iid.toTUID(), reinterpret_cast<void**>(&pv)) == Steinberg::kResultOk && pv) {
                AURADSP_DBG("[DBG VST3 showEditor] controller implements IPlugView!");
                view = pv;
            } else if (m_component->queryInterface(Steinberg::IPlugView::iid.toTUID(), reinterpret_cast<void**>(&pv)) == Steinberg::kResultOk && pv) {
                AURADSP_DBG("[DBG VST3 showEditor] component implements IPlugView!");
                view = pv;
            }
        }
        if (!view) return false;
        // 编辑器平台类型按平台选：Win32 HWND / POSIX X11Embed（E2）。
#if defined(_WIN32)
        const Steinberg::FIDString kEditorPlatformType = Steinberg::kPlatformTypeHWND;
#else
        const Steinberg::FIDString kEditorPlatformType = Steinberg::kPlatformTypeX11EmbedWindowID;
#endif
        Steinberg::tresult platSup = view->isPlatformTypeSupported(kEditorPlatformType);
        AURADSP_DBG_S("[DBG VST3 showEditor] isPlatformTypeSupported(editor) returned: " << platSup);
        if (platSup != Steinberg::kResultTrue) {
            view->release();
            return false;
        }

        EnsureVst3WindowClassRegistered();

        Steinberg::ViewRect vr;
        int width = 800, height = 600;
        if (view->getSize(&vr) == Steinberg::kResultOk) {
            width = vr.right - vr.left;
            height = vr.bottom - vr.top;
        }
        if (width < 200) width = 800;
        if (height < 150) height = 600;

        // E1：标题由调用方决定；为空时退化到插件自报名。
        // 历史版本硬编码 L"[AuraDSP] " 前缀，Dart 侧构造的
        // "<name> - AuraDSP Host" 标题从未生效（C ABI 丢弃第三参）。
        std::wstring title = utf8ToWide(m_editorTitle.empty() ? m_meta.name : m_editorTitle);
        RECT rc = {0, 0, static_cast<LONG>(width), static_cast<LONG>(height)};
        DWORD style = WS_OVERLAPPEDWINDOW;
        AdjustWindowRect(&rc, style, FALSE);

        HWND hwnd = CreateWindowExW(
            0, L"AuraDSP_VST3_Host_Window", title.c_str(),
            style, CW_USEDEFAULT, CW_USEDEFAULT,
            rc.right - rc.left, rc.bottom - rc.top,
            NULL, NULL, GetModuleHandleW(NULL), NULL);

        if (!hwnd) {
            view->release();
            return false;
        }

        m_editorHwnd = hwnd;
        m_editorOpen.store(true, std::memory_order_release);
        // C1：实例指针挂到容器窗口，WM_CLOSE 经 WndProc 分发回本实例
        // （onEditorWmClose）；同时向共享泵登记，泵异常退出时兜底销毁。
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
        m_pump->registerEditor(hwnd);

        // frame 必须存活到编辑器关闭（插件会回调），故为成员而非局部变量。
        m_view = view;
        m_plugFrame.m_hwnd = hwnd;
        m_plugFrame.m_pump = m_pump;
        m_hostApp.m_runLoop = &m_plugFrame;
        view->setFrame(&m_plugFrame);

        try {
            Steinberg::tresult attachRes = view->attached(reinterpret_cast<void*>(hwnd), kEditorPlatformType);
            if (attachRes != Steinberg::kResultOk && attachRes != Steinberg::kResultTrue) {
                AURADSP_WARN_S("[DBG VST3 showEditor] view->attached returned non-ok: " << attachRes);
                detachViewOnPumpThread(view);
                if (IsWindow(hwnd)) DestroyWindow(hwnd);
                if (m_pump) m_pump->unregisterEditor(hwnd);
                m_editorHwnd = nullptr;
                m_editorOpen.store(false, std::memory_order_release);
                return false;
            }
        } catch (const std::exception& ex) {
            AURADSP_WARN_S("[DBG VST3 showEditor] view->attached exception: " << ex.what());
            detachViewOnPumpThread(view);
            if (IsWindow(hwnd)) DestroyWindow(hwnd);
            if (m_pump) m_pump->unregisterEditor(hwnd);
            m_editorHwnd = nullptr;
            m_editorOpen.store(false, std::memory_order_release);
            return false;
        } catch (...) {
            AURADSP_WARN("[DBG VST3 showEditor] view->attached unknown exception!");
            detachViewOnPumpThread(view);
            if (IsWindow(hwnd)) DestroyWindow(hwnd);
            if (m_pump) m_pump->unregisterEditor(hwnd);
            m_editorHwnd = nullptr;
            m_editorOpen.store(false, std::memory_order_release);
            return false;
        }

        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);
        // Z16：闪现置顶——插件窗口不被 Flutter App 压在下面。
        FlashEditorToFront(hwnd);

        // C4：很多插件在 attached 之前 getSize 返回 0/0 或占位值，只有
        // attached 之后才布局出真实尺寸——所以再取一次。尺寸变化就走一遍
        // resizeView（resizeView 改容器，其后的 WM_SIZE 由 WndProc 把子窗口
        // 同步铺满客户区）。
        pollEditorSizeOnPumpThread(view, width, height);
        // C4：异步布局的插件（iZotope RX 系列为代表）真实尺寸在几十到几百
        // 毫秒后才稳定，故再挂一个短命定时器反复校正（100ms × 6 次）。
        resetSettleTicks();
        SetTimer(hwnd, kSizeSettleTimerId, 100, nullptr);
        return true;
    }

    // C4：取插件自报尺寸；与当前容器不同且合理即同步（容器 + 子窗口）。
    // 在 plugin main 线程（泵线程）上调用。
    void pollEditorSizeOnPumpThread(Steinberg::IPlugView* view, int& curW, int& curH) {
        if (!view || !m_editorHwnd || !IsWindow(m_editorHwnd)) return;
        Steinberg::ViewRect vr;
        if (view->getSize(&vr) != Steinberg::kResultOk) return;
        const int w = vr.right - vr.left;
        const int h = vr.bottom - vr.top;
        // 合理性下限：太低视为"尚未布局"，不采信（避免把容器缩成小方块）。
        if (w < 100 || h < 80) return;
        if (w == curW && h == curH) return;
        curW = w;
        curH = h;
        Steinberg::ViewRect nr{0, 0, w, h};
        try { m_plugFrame.resizeView(view, &nr); } catch (...) {}
    }

    // C4：容器定时器回调入口（泵线程，见 IPluginInstance::pollEditorSize）。
    void pollEditorSize() override {
        int curW = 0, curH = 0;
        RECT rc;
        if (m_editorHwnd && GetClientRect(m_editorHwnd, &rc)) {
            curW = rc.right - rc.left;
            curH = rc.bottom - rc.top;
        }
        if (m_view) pollEditorSizeOnPumpThread(m_view, curW, curH);
    }

    // C4：容器 WM_SIZE（泵线程）。VST3 规范——宿主把新尺寸交给 view，由
    // 插件自己调整子窗口。这是"拉大框后多出来的是空白"的根治点。
    void onEditorResize() override {
        if (!m_view || !m_editorHwnd || !IsWindow(m_editorHwnd)) return;
        RECT rc;
        if (!GetClientRect(m_editorHwnd, &rc)) return;
        const int w = rc.right - rc.left;
        const int h = rc.bottom - rc.top;
        if (w <= 0 || h <= 0) return;
        if (w == m_lastViewW && h == m_lastViewH) return;   // 防 resizeView 回环
        m_lastViewW = w;
        m_lastViewH = h;
        Steinberg::ViewRect vr{0, 0, w, h};
        try { m_view->onSize(&vr); } catch (...) {}
    }

    // IPlugView 收尾（泵线程内调用）：解绑 frame 并释放引用。
    // 顺序与官方 editorhost（WindowController::closePlugView）一致：
    // 先 setFrame(nullptr) 再 removed()——Zebra2 (u-he) 在 removed() 仍持有
    // frame 时会回调宿主 resizeView（进而 onSize 重入半拆除中的 view），
    // 导致其堆块损坏并在内部 free() 触发不可捕获的 0xC0000374 fail-fast。
    // 使用 SEH 隔离插件在退出时的内存越界，防止 0xC0000005 崩溃宿主。
    void detachViewOnPumpThread(Steinberg::IPlugView* view) {
        if (!view) return;
        // 隔离名单（editorQuarantineMatch）：插件自身 teardown 缺陷——
        // removed()/setFrame(nullptr)/release() 任一步都可能踩进其损坏的
        // teardown（fail-fast 不可捕获）。命中则整体跳过 detach，只丢弃
        // view 引用（对象泄漏，罕见路径可接受）；容器窗由
        // closeEditorOnPumpThread 正常销毁。宿主不为插件缺陷陪葬。
        if (editorQuarantineMatch(m_meta.name, m_meta.path)) {
            AURADSP_WARN("[DBG VST3 closeEditor] quarantine: 插件自身 teardown 缺陷，"
                         "跳过 removed()/release()（隔离名单，防 0xC0000374 fail-fast）");
            m_view = nullptr;
            return;
        }
#if defined(_MSC_VER)
        __try {
            view->setFrame(nullptr);
        } __except (EXCEPTION_EXECUTE_HANDLER) {}
        __try {
            view->removed();
        } __except (EXCEPTION_EXECUTE_HANDLER) {}
        __try {
            view->release();
        } __except (EXCEPTION_EXECUTE_HANDLER) {}
#else
        try { view->setFrame(nullptr); } catch (...) {}
        try { view->removed(); } catch (...) {}
        try { view->release(); } catch (...) {}
#endif
        m_view = nullptr;
    }

    void closeEditor() override {
        AURADSP_DBG("[DBG VST3 closeEditor] enter");
        /* 2026-12-09：先在调用线程停 run-loop 并作废回调令牌——即使随后
         * 的泵任务超时、插件 teardown 卡死，循环线程也已停、排队中的
         * onTimer/onFDIsSet 会凭令牌自弃，不再踩半拆除的 view（16:00
         * 孤儿回调 SIGSEGV）；且窗口有了兜底关法，不再「卸载了 UI 还
         * 留在桌面上」（用户实测）。stopLoop 幂等，泵任务内的二次调用
         * 是空转。 */
        m_plugFrame.stopLoop();
        if (!m_pump || !m_pump->isReady()) {
            m_editorOpen.store(false, std::memory_order_release);
            AURADSP_WARN("[DBG VST3 closeEditor] no plugin main thread; skip");
            return;
        }
        bool done = m_pump->postTaskAndWait([&]() { closeEditorOnPumpThread(); }, 3000);
        if (!done) {
            AURADSP_WARN("[DBG VST3 closeEditor] WARNING: close task timed out; abandoning instance");
            m_threadAbandoned.store(true, std::memory_order_release);
            /* 兜底关窗：泵线程不应答时至少让窗口从用户眼前消失。
             * POSIX 的 DestroyWindow 垫片可跨线程调用；Win32 跨线程
             * DestroyWindow 无效，改投 WM_CLOSE——泵恢复后其 WndProc
             * 会走 onEditorWmClose 正常收尾。view 的 removed()/release()
             * 仍只在泵线程做（B3 纪律），本兜底不碰。 */
            if (m_editorHwnd) {
#if defined(_WIN32)
                PostMessageW(m_editorHwnd, WM_CLOSE, 0, 0);
#else
                if (IsWindow(m_editorHwnd)) DestroyWindow(m_editorHwnd);
#endif
                m_editorHwnd = nullptr;
            }
            m_editorOpen.store(false, std::memory_order_release);
        }
    }

    // C1：用户点编辑器窗口 X —— WndProc 在泵线程上分发到此。已在 plugin
    // main 线程，直接执行收尾（与 createView/attached 同线程，无锁竞争）。
    void onEditorWmClose() override {
        closeEditorOnPumpThread();
    }

    // closeEditor 的实体（在 VST3 plugin main 线程内执行）；
    // 用户点 X 经 WndProc 分发（onEditorWmClose）时也走这里。
    void closeEditorOnPumpThread() {
        HWND hwnd = m_editorHwnd;
        // C4：卸尺寸稳定化定时器。走本路径（Dart 侧卸载）时不经过 WM_CLOSE，
        // 故必须显式 KillTimer，否则定时器会在窗口销毁后仍反复回调。
        if (hwnd) KillTimer(hwnd, kSizeSettleTimerId);
        m_plugFrame.stopLoop();
        m_hostApp.m_runLoop = nullptr;
        if (m_view) {
            detachViewOnPumpThread(m_view);
        }
        if (hwnd) {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
            if (m_pump) m_pump->unregisterEditor(hwnd);
            if (IsWindow(hwnd)) DestroyWindow(hwnd);
        }
        m_editorHwnd = nullptr;
        m_editorOpen.store(false, std::memory_order_release);
        AURADSP_DBG("[DBG VST3 closeEditor] closed on main thread");
    }

    bool isEditorOpen() const override {
        // 状态轮询路径：必须非阻塞（同 CLAP，2026-12-09 死锁定罪）。
        return m_editorOpen.load(std::memory_order_acquire) && m_editorHwnd != nullptr && isWindowAliveNonBlocking(m_editorHwnd);
    }

    // 编辑器线程曾被 detach（仍卡在插件代码里并引用 this/插件对象）。
    // manager 据此把实例移入静态隔离区而不是析构——镜像 CLAP 同款机制。
    bool abandoned() const override {
        return m_threadAbandoned.load(std::memory_order_acquire);
    }

    bool savePreset(const std::string& filePath) override {
        if (!m_isLoaded || !m_component) return false;
        if (!m_pump || !m_pump->isReady()) return false;
        // getState 属插件 main 线程交互（B3：与 initialize/createView 同线程）。
        std::vector<uint8_t> data;
        std::vector<uint8_t> ctrlData;
        bool got = m_pump->postTaskAndWait([&]() {
            // 先冲刷未被音频驱动的 GUI 编辑（影子实例），再取状态。
            flushGuiEditsIfIdle();
            applyControllerEditsOnPumpThread();
            auto stream = new Vst3MemoryStream();
            Steinberg::tresult res = m_component->getState(stream);
            if (res == Steinberg::kResultOk) data = stream->m_data;
            stream->release();
            // PLG-79: controller state is part of the preset (editor-only
            // parameters live there); single-component plugins share the
            // component state, no second segment.
            if (m_controller && !m_controllerIsComponent) {
                auto cstream = new Vst3MemoryStream();
                if (m_controller->getState(cstream) == Steinberg::kResultOk) {
                    ctrlData = cstream->m_data;
                }
                cstream->release();
            }
        }, 3000);
        if (!got || data.empty()) {
            if (!got) m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }

        fs::path p(filePath);
        if (p.has_parent_path() && !fs::exists(p.parent_path())) {
            fs::create_directories(p.parent_path());
        }

        // 原子写 + 写流校验（2026-11-08 审计·预设中2/低1）：旧实现直写
        // 目标且不查流状态，磁盘满会留下截断文件却报成功。
        // PLG-79 container: magic + u64 compLen + comp + u64 ctrlLen +
        // ctrl. Legacy files (raw component state) still load below.
        std::vector<uint8_t> file;
        const char magic[10] = {'A','U','R','A','V','S','T','3','P','1'};
        file.insert(file.end(), magic, magic + 10);
        auto putLen = [&file](uint64_t n) {
            for (int i = 0; i < 8; ++i) file.push_back(static_cast<uint8_t>(n >> (8 * i)));
        };
        putLen(data.size());
        file.insert(file.end(), data.begin(), data.end());
        putLen(ctrlData.size());
        file.insert(file.end(), ctrlData.begin(), ctrlData.end());
        return preset_io::writeFileAtomic(
            filePath, [&file](std::ofstream& ofs) {
                ofs.write(reinterpret_cast<const char*>(file.data()),
                          static_cast<std::streamsize>(file.size()));
                return ofs.good();
            });
    }

    bool loadPreset(const std::string& filePath) override {
        if (!m_isLoaded || !m_component) return false;
        if (!fs::exists(filePath)) return false;
        if (!m_pump || !m_pump->isReady()) return false;

        std::ifstream ifs(filePath, std::ios::binary);
        if (!ifs) return false;
        ifs.seekg(0, std::ios::end);
        const std::streamoff endPos = ifs.tellg();
        /* PLG-01（全项目审查 S7）：整读必须设上限。同层对照——CLAP 流式
         * 读取、VST2 有容器尺寸校验、引擎其余加载器均有硬顶；此处旧实现
         * 无上限，且 tellg 失败返回 -1 时强转 size_t 会变成天文数字直接
         * 抛 bad_alloc。256MiB 远超任何合法 VST3 状态块，只挡损坏/被替
         * 换的超大文件造成的无界分配。 */
        constexpr std::streamoff kMaxPresetBytes = 256ll * 1024 * 1024;
        if (endPos < 0 || endPos > kMaxPresetBytes) return false;
        const size_t sz = static_cast<size_t>(endPos);
        ifs.seekg(0, std::ios::beg);
        std::vector<uint8_t> buf(sz);
        ifs.read(reinterpret_cast<char*>(buf.data()), static_cast<std::streamsize>(sz));
        // 读完整性（审计·预设低2）：尺寸读取后文件被截断/并发改写时
        // 不得把零填充尾部送去 setState。
        if (ifs.gcount() != static_cast<std::streamsize>(sz)) return false;

        // setState/setComponentState 属插件 main 线程交互（B3）。
        // PLG-79: unwrap container if present; legacy raw component
        // state passes through unchanged.
        std::vector<uint8_t> ctrlBuf;
        {
            const char magic[10] = {'A','U','R','A','V','S','T','3','P','1'};
            if (buf.size() >= 18 && std::memcmp(buf.data(), magic, 10) == 0) {
                auto getLen = [&buf](size_t off) {
                    uint64_t n = 0;
                    for (int i = 0; i < 8; ++i) n |= uint64_t(buf[off + i]) << (8 * i);
                    return n;
                };
                const uint64_t compLen = getLen(10);
                if (compLen <= buf.size() - 18) {
                    size_t ctrlOff = 18 + static_cast<size_t>(compLen);
                    if (buf.size() >= ctrlOff + 8) {
                        const uint64_t ctrlLen = getLen(ctrlOff);
                        if (ctrlLen <= buf.size() - ctrlOff - 8) {
                            ctrlBuf.assign(buf.begin() + ctrlOff + 8,
                                           buf.begin() + ctrlOff + 8 + static_cast<size_t>(ctrlLen));
                            buf.assign(buf.begin() + 18,
                                       buf.begin() + 18 + static_cast<size_t>(compLen));
                        }
                    }
                }
            }
        }
        bool ok = false;
        bool ran = m_pump->postTaskAndWait([&]() {
            {
                std::lock_guard<std::mutex> lk(m_ctrlEditMutex);
                m_ctrlEdits.clear();
            }
            auto stream = new Vst3MemoryStream();
            stream->m_data = std::move(buf);
            Steinberg::tresult res = m_component->setState(stream);
            bool ctrlOk = true;
            if (res == Steinberg::kResultOk && m_controller) {
                stream->seek(0, Steinberg::IBStream::kIBSeekSet, nullptr);
                const Steinberg::tresult cres =
                    m_controller->setComponentState(stream);
                // 控制器结果计入成败（审计·预设低2）；kNotImplemented
                // 表示控制器无状态处理、不算失败。
                ctrlOk = (cres == Steinberg::kResultOk ||
                          cres == Steinberg::kNotImplemented);
                // PLG-79: restore controller segment when present.
                if (ctrlOk && !ctrlBuf.empty() && !m_controllerIsComponent) {
                    auto cstream = new Vst3MemoryStream();
                    cstream->m_data = ctrlBuf;
                    const Steinberg::tresult csRes = m_controller->setState(cstream);
                    ctrlOk = (csRes == Steinberg::kResultOk ||
                              csRes == Steinberg::kNotImplemented);
                    cstream->release();
                }
            }
            stream->release();
            ok = (res == Steinberg::kResultOk) && ctrlOk;
        }, 3000);
        if (!ran) {
            m_threadAbandoned.store(true, std::memory_order_release);
            return false;
        }
        return ok;
    }

private:
    platform::ModuleLoadToken m_module;
    // 模块级入口会话（InitDll/ExitDll 的引用计数持有，见
    // module_entry_session.h）：load 成功后持有至 unload 释放。
    std::shared_ptr<ModuleEntrySession> m_entrySession;
    bool m_entrySessionHeld = false;
    Steinberg::IPluginFactory* m_factory = nullptr;
    Steinberg::Vst::IComponent* m_component = nullptr;
    Steinberg::Vst::IAudioProcessor* m_processor = nullptr;
    Steinberg::Vst::IEditController* m_controller = nullptr;
    bool m_controllerIsComponent = false;  // PLG-41
    int32_t m_mainInBus = 0;               // PLG-48
    int32_t m_mainOutBus = 0;              // PLG-48

    AuraComponentHandler m_componentHandler;
    AuraHostApplication m_hostApp;

    /* GUI 编辑回灌表（recordGuiEdit/drainGuiEdits/flushGuiEditsIfIdle 用，
     * 2026-12-09）：开放寻址 + seqlock，key = ParamID+1（0 = 空槽）。 */
    struct GuiEditSlot {
        std::atomic<uint32_t> key{0};
        std::atomic<uint64_t> seq{0};
        std::atomic<double> value{0.0};
    };
    static constexpr size_t kGuiEditSlots = 256;
    GuiEditSlot m_guiEdits[kGuiEditSlots];
    std::atomic<bool> m_guiEditsPending{false};
    AuraParamChanges m_paramChanges;
    /* 跨实例联动的控制器状态补写（VB 多组引擎）：源 GUI 改参经注册表
     * 到达本实例，处理器走 m_guiEdits，控制器在泵线程 setParamNormalized。
     * 仅控制线程/泵线程访问，不触碰 RT 路径。 */
    std::mutex m_ctrlEditMutex;
    std::vector<std::pair<Steinberg::Vst::ParamID, Steinberg::Vst::ParamValue>>
        m_ctrlEdits;
    std::atomic<bool> m_ctrlSyncScheduled{false};
    /* 输出参数变更接收对象：process() 恒须给出非空指针——DPF 系插件
     * （Zam 等）在其为空时断言失败且行为异常（2026-12-09 实测 stderr
     * "outparamsptr != nullptr"）。内容（表针等回写）本宿主暂不消费，
     * 只承接。 */
    AuraParamChanges m_outParamChanges;
    std::atomic<int64_t> m_lastProcessMs{0};

    PluginMetadata m_meta;
    bool m_isLoaded = false;
    // F-2（2026-10-23）：m_isActive/m_bypassed 跨线程访问（控制线程
    // setBypass/activate/deactivate 写，音频线程 process 读）改原子——
    // 裸 bool 是数据竞争（UB：编译器可缓存寄存器致旁路切换延迟生效），
    // 并与 PluginHostManager::bypassed / ProcessPluginProxy::m_bypassed
    // 的原子口径统一。
    // m_lifecycleBypassed = 插件生命周期（setProcessing/setActive）当前
    // 已处的旁路态，由泵线程切换完成后发布；音频线程见「请求态与已应用
    // 态不一致」时直通，绝不在插件尚处停态时调其 process()。
    // m_inPluginProcess = 插件 process() 在途标志：泵线程切生命周期前
    // 等它退出（VST3 规范——setActive 不得与 process 并发）。
    std::atomic<bool> m_isActive{false};
    std::atomic<bool> m_bypassed{false};
    std::atomic<bool> m_lifecycleBypassed{false};
    std::atomic<bool> m_inPluginProcess{false};
    double m_sampleRate = 48000.0;
    uint32_t m_maxBlockSize = 1024;
    int64_t m_continuousTimeSamples = 0;
    int64_t m_systemTime100ns = 0;      // L10：推算用 systemTime 基准（100ns）
    uint32_t m_blocksSinceTimeSync = 0; // L10：距上次 OS 时钟重同步的块数
    int32_t m_inChannels = 2;
    int32_t m_outChannels = 2;
    int32_t m_channelHint = 2;
    int32_t m_numInputBusses = 1;
    int32_t m_numOutputBusses = 1;
    std::vector<Steinberg::Vst::AudioBusBuffers> m_inBusses;
    std::vector<Steinberg::Vst::AudioBusBuffers> m_outBusses;
    std::vector<int32_t> m_inBusChannels;
    std::vector<int32_t> m_outBusChannels;
    std::vector<uint8_t> m_inBusActive;
    std::vector<uint8_t> m_outBusActive;
    std::vector<std::vector<std::vector<float>>> m_auxInBuffers;
    std::vector<std::vector<float*>> m_auxInPtrs;
    std::vector<std::vector<std::vector<float>>> m_auxOutBuffers;
    std::vector<std::vector<float*>> m_auxOutPtrs;
    PluginBusInfo m_busInfo;

    HWND m_editorHwnd = nullptr;
    // E1：调用方（Dart）传来的窗口标题；为空时退化为 m_meta.name。
    // 同步语义同 CLAP 实例：写于任务提交前，读于泵线程内。
    std::string m_editorTitle;
    std::atomic<bool> m_editorOpen{false};
    // 泵线程挂死后置位；unload 与 manager 隔离逻辑据此放弃销毁。
    std::atomic<bool> m_threadAbandoned{false};

    // IPlugView 当前打开的编辑器视图（泵线程独占访问）。
    Steinberg::IPlugView* m_view = nullptr;
    // C4：上次交给 view 的尺寸，防 resizeView → SetWindowPos → WM_SIZE →
    // onSize → resizeView 的回环。
    int m_lastViewW = 0;
    int m_lastViewH = 0;
    // frame 必须存活到编辑器关闭（插件会回调 setFrame 指针）。
    AuraPlugFrame m_plugFrame;

    // ---- 共享 plugin main 线程（C1 2026-10-12，按模块共享）----
    // B3 时为每实例一条线程；C1 多槽挂载同一 DLL 时两条线程会互斥 JUCE
    // MessageManager 归属 → 死锁，故改为按规范化二进制路径共享
    // （ModulePumpThread::acquire），引用计数归零时线程才停。
    std::shared_ptr<ModulePumpThread> m_pump;
    std::string m_moduleKey;
};
std::unique_ptr<IPluginInstance> createVst3Instance() {
    return std::make_unique<Vst3PluginInstance>();
}

} // namespace auradsp
