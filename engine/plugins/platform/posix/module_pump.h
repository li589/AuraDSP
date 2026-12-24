#pragma once
// ModulePumpThread —— POSIX 对应物（二期阶段一，2026-11-02）。
//
// 与 platform/win32/module_pump.h 同类名、同公共 API、同本质不变量：
//   - 按规范化模块路径共享一条 plugin main 线程（同 .so 多实例
//     共享静态状态，线程必须唯一——C1 的原始动机在 ELF 世界同样
//     成立：dlopen 同路径返回同一句柄）；
//   - acquire 幂等；毒化（任务抛异常）的泵永不复用；
//   - PumpDeleter：线程停得下来才 delete，停不下来故意泄漏
//     （挂死线程栈上仍有引用，delete 即 UAF——隔离区哲学同
//     Win32 版）。
// 实现差异：Win32 消息循环 → 条件变量任务队列；编辑器窗口的
// 事件/定时器分发经循环钩子接入（guiX11Dispatch，编辑器阶段
// 2026-11-04；registerEditor 首登记时安装，10ms 节拍）。
// 任务守卫：Win32 版用 SEH 捕获硬件异常，POSIX 无等价物，用
// C++ 异常捕获兜底（探针实测通路成立；段错误级崩溃的隔离由
// 进程外宿主阶段四承担，与架构分工一致）。
#include "debug_log.h"
#include "plugin_thread.h"
#include "win32_compat.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <functional>
#include <future>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>

namespace auradsp {

class ModulePumpThread {
public:
    using Task = std::function<void()>;
    /* T7（2026-12-17）：与 Win32 同口径的三态结果；既有 bool 语义不变
     * （只有 Ran 为 true）。 */
    enum class TaskOutcome {
        Ran,
        CancelledBeforeStart,
        RanLate,
        Threw,
    };

    // 按规范化二进制路径取得（必要时新建）该模块的共享泵线程。
    // 返回 nullptr = 线程起不来（调用方按加载失败处理）。
    static std::shared_ptr<ModulePumpThread> acquire(const std::string& key) {
        std::lock_guard<std::mutex> lock(s_registryMutex);
        auto it = s_registry.find(key);
        if (it != s_registry.end()) {
            if (auto existing = it->second.lock()) {
                if (!existing->m_abandoned.load(std::memory_order_acquire)) {
                    return existing;
                }
            }
        }
        auto* raw = new ModulePumpThread();
        std::shared_ptr<ModulePumpThread> pump(raw, PumpDeleter{});
        if (!raw->start()) {
            raw->m_abandoned.store(true, std::memory_order_release);
            return nullptr;
        }
        s_registry[key] = pump;
        return pump;
    }

    bool isReady() const { return m_ready.load(std::memory_order_acquire); }
    bool isAbandoned() const { return m_abandoned.load(std::memory_order_acquire); }
    DWORD threadId() const { return m_threadId; }
    // PLG-44: true only on the pump (plugin main) thread itself.
    bool isPumpThread() const {
        return m_ready.load(std::memory_order_acquire) &&
               m_pumpThreadId.load(std::memory_order_acquire) ==
                   std::this_thread::get_id();
    }

    // 提交任务到 plugin main 线程并等待完成（有界超时）。
    // 返回 false = 线程停摆/毒化或超时（调用方走废弃隔离路径）。
    bool postTask(Task fn) {
        if (m_stopRequested.load(std::memory_order_acquire) ||
            m_abandoned.load(std::memory_order_acquire)) {
            return false;
        }
        {
            std::lock_guard<std::mutex> lock(m_taskMutex);
            if (m_tasks.size() >= kMaxQueuedTasks) return false;
            m_tasks.emplace_back(std::move(fn));
        }
        m_cv.notify_one();
        return true;
    }

    // PLG-02: outcome must distinguish ran / threw / discarded /
    // timed-out-before-start. A queued task that times out is
    // cancelled and never executes (callers capture stack state by
    // reference; late execution would touch a destroyed frame). A
    // task already running at the deadline is waited out -- the
    // deadline is reported as failure, but returning while it still
    // touches caller state would be a use-after-free.
    bool postTaskAndWait(Task fn, DWORD timeoutMs,
                         TaskOutcome* outcome = nullptr) {
        if (m_pumpThreadId.load(std::memory_order_acquire) ==
            std::this_thread::get_id()) {
            // Self-call (PLG-37): queueing would deadlock until the
            // timeout; run inline on the pump thread instead.
            try {
                fn();
                if (outcome) *outcome = TaskOutcome::Ran;
                return true;
            } catch (...) {
                m_abandoned.store(true, std::memory_order_release);
                if (outcome) *outcome = TaskOutcome::Threw;
                return false;
            }
        }
        if (m_stopRequested.load(std::memory_order_acquire) ||
            m_abandoned.load(std::memory_order_acquire)) {
            if (outcome) *outcome = TaskOutcome::CancelledBeforeStart;
            return false;
        }
        // state: 0=queued 1=running 2=cancelled
        auto state = std::make_shared<std::atomic<int>>(0);
        auto task = std::make_shared<std::packaged_task<void()>>(
            [fn = std::move(fn), state]() mutable {
            int expected = 0;
            if (!state->compare_exchange_strong(expected, 1,
                                                std::memory_order_acq_rel)) {
                return;  // cancelled while queued: never touch captures
            }
                fn();
            });
        auto fut = task->get_future();
        {
            std::lock_guard<std::mutex> lock(m_taskMutex);
            if (m_tasks.size() >= kMaxQueuedTasks) {
                if (outcome) *outcome = TaskOutcome::CancelledBeforeStart;
                return false;
            }
            // packaged_task moves into the queue: if the queue is
            // cleared (poisoning), it is destroyed and the future
            // completes with broken_promise instead of hanging.
            m_tasks.emplace_back([task]() { (*task)(); });
            task.reset();  // queue owns the only reference now
        }
        m_cv.notify_one();
        if (fut.wait_for(std::chrono::milliseconds(timeoutMs)) ==
            std::future_status::ready) {
            try {
                fut.get();  // rethrows task exception / broken_promise
                const bool ran = state->load(std::memory_order_acquire) == 1;
                if (outcome)
                    *outcome = ran ? TaskOutcome::Ran
                                   : TaskOutcome::CancelledBeforeStart;
                return ran;
            } catch (...) {
                /* [RV18-ENG-37] 毒化清空队列销毁 packaged_task →
                 * broken_promise，任务从未运行（state==0）应报
                 * CancelledBeforeStart 而非 Threw。 */
                if (outcome)
                    *outcome = state->load(std::memory_order_acquire) == 0
                                   ? TaskOutcome::CancelledBeforeStart
                                   : TaskOutcome::Threw;
                return false;
            }
        }
        int expected = 0;
        if (state->compare_exchange_strong(expected, 2,
                                           std::memory_order_acq_rel)) {
            if (outcome) *outcome = TaskOutcome::CancelledBeforeStart;
            return false;  // cancelled before start; will never run
        }
        // Already running: wait it out (see header comment), but
        // still report the missed deadline as failure.
        fut.wait();
        try {
            fut.get();
            if (outcome) *outcome = TaskOutcome::RanLate;
        } catch (...) {
            if (outcome) *outcome = TaskOutcome::Threw;
        }
        return false;
    }

    // 编辑器登记：首个编辑器登记时给本泵装上 X11 分发钩子
    // （guiX11Dispatch：事件 + 定时器，语义对齐 Win32 的
    // DispatchMessageW 循环）。钩子内部以原子标志早退，无窗口
    // 时每 10ms 一次空转检查；unregister 不卸载（钩子无状态、
    // 跨编辑器复用）。
    void registerEditor(HWND) { setLoopHook(&guiX11Dispatch); }
    void unregisterEditor(HWND) {}

    // 循环钩子：主循环在每轮（任务后/等待超时后）于泵线程调用。
    void setLoopHook(std::function<void()> hook) {
        std::lock_guard<std::mutex> lock(m_hookMutex);
        m_loopHook = std::move(hook);
    }

private:
    ModulePumpThread() = default;
    ~ModulePumpThread() = default;

    struct PumpDeleter {
        void operator()(ModulePumpThread* p) const {
            if (p->stop()) {
                delete p;
                return;
            }
            AURADSP_WARN("[DBG Pump] deleter: thread unresponsive; leaking pump object (quarantine)");
        }
    };
    friend struct PumpDeleter;

    bool start() {
        m_ready.store(false, std::memory_order_release);
        m_stopRequested.store(false, std::memory_order_release);
        m_abandoned.store(false, std::memory_order_release);
        m_thread = std::thread([this]() { mainLoop(); });
        for (int i = 0; i < 200 && !m_ready.load(std::memory_order_acquire); ++i) {
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
        if (!m_ready.load(std::memory_order_acquire)) {
            AURADSP_WARN("[DBG Pump] main thread failed to start");
            stop();
            return false;
        }
        return true;
    }

    // 请求线程退出并等待（有界 3 秒）。true = 已干净退出；
    // false = 挂死（调用方按泄漏处理，本对象不得 delete）。
    bool stop() {
        // PLG-01: serialize stop() and remember a detached thread
        // forever -- a second stop() after detach must keep
        // reporting failure so PumpDeleter leaks the object instead
        // of deleting memory the hung thread still references.
        std::lock_guard<std::mutex> stopLock(m_stopMutex);
        if (m_detached) return false;
        if (!m_thread.joinable()) return true;
        m_stopRequested.store(true, std::memory_order_release);
        m_cv.notify_all();
        auto done = std::make_shared<std::atomic<bool>>(false);
        std::thread waiter([this, done]() {
            if (m_thread.joinable()) m_thread.join();
            done->store(true, std::memory_order_release);
        });
        const auto deadline =
            std::chrono::steady_clock::now() + std::chrono::seconds(3);
        while (!done->load(std::memory_order_acquire)) {
            if (std::chrono::steady_clock::now() > deadline) {
                m_abandoned.store(true, std::memory_order_release);
                m_detached = true;
                waiter.detach();
                return false;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        waiter.join();
        return true;
    }

    void mainLoop() {
        // CLAP host thread-check 回调据此识别 main thread（与
        // Win32 版同语义：显式置位，不依赖默认值）。
        t_pluginThreadRole = PluginThreadRole::Main;
        m_pumpThreadId.store(std::this_thread::get_id(),
                             std::memory_order_release);
        m_threadId = 1; // POSIX 无 Win32 tid 语义；调用方只作诊断
        m_ready.store(true, std::memory_order_release);
        for (;;) {
            std::function<void()> task;
            std::function<void()> hook;
            {
                std::lock_guard<std::mutex> hlock(m_hookMutex);
                hook = m_loopHook;
            }
            {
                std::unique_lock<std::mutex> lock(m_taskMutex);
                auto pred = [this]() {
                    return !m_tasks.empty() ||
                           m_stopRequested.load(std::memory_order_acquire);
                };
                if (hook) {
                    // 有编辑器分发需求：10ms 节拍等待，保证 X 事件
                    // 与编辑器定时器（尺寸稳定化 100ms / VST2 idle
                    // 30ms / CLAP 定时器）的时效。
                    m_cv.wait_for(lock, std::chrono::milliseconds(10), pred);
                } else {
                    m_cv.wait(lock, pred);
                }
                if (m_tasks.empty()) {
                    if (m_stopRequested.load(std::memory_order_acquire)) break;
                } else {
                    task = std::move(m_tasks.front());
                    m_tasks.pop_front();
                }
            }
            if (task) {
                runTaskGuarded(&task);
                if (m_abandoned.load(std::memory_order_acquire)) {
                    // 本任务崩溃：丢弃后续任务（等待方超时 → 实例隔离）。
                    std::lock_guard<std::mutex> lock(m_taskMutex);
                    m_tasks.clear();
                    break;
                }
            }
            if (hook) {
                try {
                    hook();
                } catch (...) {
                    AURADSP_WARN("[DBG Pump] loop hook threw; ignored");
                }
            }
        }
    }

    void runTaskGuarded(std::function<void()>* task) {
        try {
            (*task)();
        } catch (...) {
            AURADSP_WARN("[DBG Pump] task threw; poisoning pump");
            m_abandoned.store(true, std::memory_order_release);
        }
    }

    static constexpr size_t kMaxQueuedTasks = 1024;
    std::thread m_thread;
    std::atomic<std::thread::id> m_pumpThreadId{};
    std::mutex m_stopMutex;
    bool m_detached = false;  // guarded by m_stopMutex
    DWORD m_threadId = 0;
    std::atomic<bool> m_ready{false};
    std::atomic<bool> m_stopRequested{false};
    std::atomic<bool> m_abandoned{false};
    std::mutex m_taskMutex;
    std::condition_variable m_cv;
    std::deque<std::function<void()>> m_tasks;
    std::mutex m_hookMutex;
    std::function<void()> m_loopHook;

    // registry：key = 规范化二进制路径（小写、canonical）。
    // weak_ptr 使最后一实例卸载后条目自然过期；static 声明为
    // inline 以与 Win32 版同生命周期语义（进程级）。
    inline static std::mutex s_registryMutex;
    inline static std::map<std::string, std::weak_ptr<ModulePumpThread>> s_registry;
};

} // namespace auradsp
