#pragma once
// ModuleEntrySession —— 插件模块级入口生命周期会话（2026-12-09）。
//
// CLAP 的 clap_entry->init/deinit 与 VST3 的 InitDll/ExitDll（POSIX 为
// ModuleEntry/ModuleExit）都是「模块装载级」调用，不是实例级：init 后
// 工厂才有效，deinit 会把工厂永久作废。LSP 实证（纯 CLAP 探针复现）：
// init→建实例→init→建实例→毁一实例→deinit→init 返回 true，但
// get_factory 恒 null——模块在进程内被毒化，只能靠真正卸载重装恢复。
//
// 旧实现按实例调用 init/deinit：替换流程里新实例先建、旧实例后毁，
// deinit 在另一实例存活时执行，于是同模块第 3 次加载起必 load_failed
// （载任意其他模块、或全卸载使模块真正重装后恢复）。
//
// 本注册表按规范化模块路径引用计数：首个存活实例负责 init、最后一个
// 实例负责 deinit；metadata 探针在会话存活时不得自行 init/deinit
// （见 hasLiveSession）。
//
// 线程纪律：init/deinit 的实际调用由格式层在共享泵线程内完成（与既有
// 拓扑一致；加载失败的调用方清理路径除外，那里旧实现本就在调用线程
// 直接调 exit）。本类只管计数与状态，计数变更须在 session->mutex 下。
#include <map>
#include <memory>
#include <mutex>
#include <string>

namespace auradsp {

struct ModuleEntrySession {
    const void* entryPoint = nullptr;  // 模块入口身份（模块装载期内恒定）
    int refs = 0;                      // 持有会话的存活实例数
    bool initialized = false;          // init 已成功且尚未 deinit
    std::mutex mutex;
};

class ModuleEntrySessionRegistry {
public:
    // 取得 key 对应的会话：存活会话（refs>0）直接复用；已归零会话仅当
    // 入口身份一致时复用（模块未真正卸载重装），否则新建。
    std::shared_ptr<ModuleEntrySession> acquire(const std::string& key,
                                                const void* entryPoint) {
        std::lock_guard<std::mutex> lock(m_mutex);
        auto it = m_sessions.find(key);
        if (it != m_sessions.end()) {
            if (auto s = it->second.lock()) {
                std::lock_guard<std::mutex> slock(s->mutex);
                if (s->refs > 0 || s->entryPoint == entryPoint) return s;
            }
        }
        auto s = std::make_shared<ModuleEntrySession>();
        s->entryPoint = entryPoint;
        m_sessions[key] = s;
        return s;
    }

    // 是否存在存活会话（探针据此跳过自身的 init/deinit）。
    bool hasLiveSession(const std::string& key) const {
        std::lock_guard<std::mutex> lock(m_mutex);
        auto it = m_sessions.find(key);
        if (it == m_sessions.end()) return false;
        auto s = it->second.lock();
        if (!s) return false;
        std::lock_guard<std::mutex> slock(s->mutex);
        return s->refs > 0;
    }

private:
    mutable std::mutex m_mutex;
    std::map<std::string, std::weak_ptr<ModuleEntrySession>> m_sessions;
};

inline ModuleEntrySessionRegistry& moduleEntrySessions() {
    static ModuleEntrySessionRegistry registry;
    return registry;
}

} // namespace auradsp
