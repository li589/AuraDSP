#include "control_call_guard.h"
#include "engine_internal.h"
#include "platform/port/module.h"
#include "plugins/driver/plugin_chain_component.h"

#include <cstring>
#include <string>
#include <vector>

namespace {

auradsp::PluginHostManager* plugin_host(auradsp_handle h) {
    return (h && h->plugin.chain) ? &h->plugin.chain->host() : nullptr;
}

bool trusted_from_c(const auradsp_plugin_trusted_identity* in,
                    auradsp::platform::ModuleTrustedIdentity& out) {
    if (!in || !in->resolved_path || !*in->resolved_path) return false;
    out.resolvedPath = in->resolved_path;
    out.binaryPath = in->binary_path ? in->binary_path : "";
    out.isDirectory = in->is_directory != 0;
    out.size = in->size;
    out.modifiedUs = in->modified_us;
    out.changedUs = in->changed_us;
    out.mode = in->mode;
    out.hasBinary = !out.binaryPath.empty();
    out.binarySize = in->binary_size;
    out.binaryModifiedUs = in->binary_modified_us;
    out.binaryChangedUs = in->binary_changed_us;
    out.binaryMode = in->binary_mode;
    return true;
}

int plugin_probe_impl(auradsp_handle h, const char* path,
                      const auradsp_plugin_trusted_identity* trusted_c,
                      bool require_trusted,
                      char* out_json, int out_cap,
                      char* err_out, int err_cap) {
    auto write_err = [&](const char* e) -> int {
        if (err_out && err_cap > 0) {
            const size_t n = std::strlen(e);
            const size_t c = n < (size_t)(err_cap - 1) ? n : (size_t)(err_cap - 1);
            std::memcpy(err_out, e, c);
            err_out[c] = '\0';
        }
        return 0;
    };
    ControlCallGuard guard(h);
    if (!guard.ok()) return write_err("invalid-arg");
    auto* host = plugin_host(h);
    if (!host || !path || !*path) return write_err("invalid-arg");
    if (!out_json || out_cap <= 1) return write_err("buffer-too-small");
    auradsp::platform::ModuleTrustedIdentity trusted;
    const auradsp::platform::ModuleTrustedIdentity* trusted_ptr = nullptr;
    if (trusted_c) {
        if (!trusted_from_c(trusted_c, trusted)) {
            return write_err("invalid-trusted-identity");
        }
        trusted_ptr = &trusted;
    } else if (require_trusted) {
        return write_err("invalid-trusted-identity");
    }

    std::vector<auradsp::PluginMetadata> metas;
    std::string err;
    if (!host->probePluginViaHost(path, metas, err, trusted_ptr)) {
        return write_err(err.empty() ? "probe-failed" : err.c_str());
    }

    std::string json = "[";
    for (size_t i = 0; i < metas.size(); ++i) {
        if (i) json += ',';
        json += metas[i].toJson();
    }
    json += ']';
    if ((int)json.size() + 1 > out_cap) return write_err("buffer-too-small");
    std::memcpy(out_json, json.data(), json.size());
    out_json[json.size()] = '\0';
    if (err_out && err_cap > 0) err_out[0] = '\0';
    return 1;
}

int plugin_slot_load_impl(auradsp_handle h, int slot, const char* path,
                          const char* plugin_id,
                          const auradsp_plugin_trusted_identity* trusted_c,
                          bool require_trusted) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || !path || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    auradsp::platform::ModuleTrustedIdentity trusted;
    const auradsp::platform::ModuleTrustedIdentity* trusted_ptr = nullptr;
    if (trusted_c) {
        if (!trusted_from_c(trusted_c, trusted)) return 0;
        trusted_ptr = &trusted;
    } else if (require_trusted) {
        return 0;
    }
    std::string id = plugin_id ? plugin_id : "";
    /* 控制线程先补建 PDC 延迟线，再发布插件的 active 状态；音频线程不分配。
     * 分配失败（OOM）时关闭 PDC：插件仍可加载，RT 走直通/无补偿，不崩。 */
    if (h->plugin.chain &&
        !h->plugin.chain->ensureDelayLines((size_t)slot)) {
        h->plugin.chain->setPdc(false);
    }
    bool ok = host->loadPluginSlot((size_t)slot, path, id, h->sample_rate,
                                   (uint32_t)h->max_block, trusted_ptr);
    return ok ? 1 : 0;
}

int plugin_slot_load_async_impl(auradsp_handle h, int slot, const char* path,
                                const char* plugin_id,
                                const auradsp_plugin_trusted_identity* trusted_c,
                                bool require_trusted) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    auradsp::platform::ModuleTrustedIdentity trusted;
    const auradsp::platform::ModuleTrustedIdentity* trusted_ptr = nullptr;
    if (trusted_c) {
        if (!trusted_from_c(trusted_c, trusted)) return 0;
        trusted_ptr = &trusted;
    } else if (require_trusted) {
        return 0;
    }
    std::string p = path ? path : "";
    std::string id = plugin_id ? plugin_id : "";
    if (h->plugin.chain &&
        !h->plugin.chain->ensureDelayLines((size_t)slot)) {
        h->plugin.chain->setPdc(false);
    }
    return host->submitSlotLoadAsync((size_t)slot, p, id,
        host->getSampleRate(), host->getMaxBlockSize(), trusted_ptr) ? 1 : 0;
}

} // namespace

extern "C" {

int auradsp_plugin_scan(auradsp_handle h, const char* extra_dirs_json, int deep_scan) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
#ifdef AURADSP_NO_PLUGIN_EDITOR
    // APO 风味（Part I D1/Q0-5）：扫描与编辑器永留 App 侧，
    // 本风味在 ABI 边界返回与 stub 一致的不支持口径。
    (void)h; (void)extra_dirs_json; (void)deep_scan;
    return 0;
#else
    auto* host = plugin_host(h);
    if (!host) return 0;
    std::string extra = extra_dirs_json ? extra_dirs_json : "";
    return host->scanPlugins(extra, deep_scan != 0);
#endif
}

int auradsp_plugin_scan_begin(auradsp_handle h, const char* extra_dirs_json, int deep_scan) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
#ifdef AURADSP_NO_PLUGIN_EDITOR
    (void)h; (void)extra_dirs_json; (void)deep_scan;
    return 0;
#else
    auto* host = plugin_host(h);
    if (!host) return 0;
    std::string extra = extra_dirs_json ? extra_dirs_json : "";
    return host->scanBegin(extra, deep_scan != 0);
#endif
}

int auradsp_plugin_scan_step(auradsp_handle h, int max_items) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
#ifdef AURADSP_NO_PLUGIN_EDITOR
    (void)h; (void)max_items;
    return 0;
#else
    auto* host = plugin_host(h);
    if (!host) return 0;
    return host->scanStep(max_items);
#endif
}

int auradsp_plugin_scan_progress(auradsp_handle h, int* out_total) {
    ControlCallGuard guard(h);
    if (!guard.ok()) { if (out_total) *out_total = 0; return -1; }
#ifdef AURADSP_NO_PLUGIN_EDITOR
    (void)h;
    if (out_total) *out_total = 0;
    return -1;
#else
    auto* host = plugin_host(h);
    if (!host) return -1;
    int processed = host->scanProcessed();
    if (out_total) *out_total = host->scanTotal();
    return processed;
#endif
}

int auradsp_plugin_scan_end(auradsp_handle h) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
#ifdef AURADSP_NO_PLUGIN_EDITOR
    (void)h;
    return 0;
#else
    auto* host = plugin_host(h);
    if (!host) return 0;
    return host->scanEnd();
#endif
}

int auradsp_plugin_get_count(auradsp_handle h) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host) return 0;
    return (int)host->getScannedCount();
}

int auradsp_plugin_get_item(auradsp_handle h, int index, char* out_json, int max_len) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || !out_json || max_len <= 1 || index < 0) return 0;
    std::string json = host->getScannedItemJson((size_t)index);
    if (json.length() >= (size_t)max_len) {
        memcpy(out_json, json.data(), (size_t)(max_len - 1));
        out_json[max_len - 1] = '\0';
        return max_len - 1;
    }
    memcpy(out_json, json.data(), json.length());
    out_json[json.length()] = '\0';
    return (int)json.length();
}

int auradsp_plugin_get_all(auradsp_handle h, char* out_json, int max_len) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || !out_json || max_len <= 1) return 0;
    std::string json = host->getAllScannedJson();
    if (json.length() >= (size_t)max_len) {
        memcpy(out_json, json.data(), (size_t)(max_len - 1));
        out_json[max_len - 1] = '\0';
        return max_len - 1;
    }
    memcpy(out_json, json.data(), json.length());
    out_json[json.length()] = '\0';
    return (int)json.length();
}

int auradsp_plugin_get_num_slots(auradsp_handle h) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return (int)auradsp::PluginHostManager::kMaxPluginSlots;
    (void)h;
    return (int)auradsp::PluginHostManager::kMaxPluginSlots;
}

int auradsp_plugin_probe(auradsp_handle h, const char* path,
                         char* out_json, int out_cap,
                         char* err_out, int err_cap) {
    /* P1（2026-12-07）：挂载前预检。强制走宿主，不在本进程加载——插件在
     * 模块初始化里崩掉时，只有宿主进程会死，本进程还能把 "host-crashed"
     * 一路报回 App 并登记隔离名单。 */
    return plugin_probe_impl(h, path, nullptr, false, out_json, out_cap,
                             err_out, err_cap);
}

int auradsp_plugin_probe_trusted(auradsp_handle h, const char* path,
                                 const auradsp_plugin_trusted_identity* trusted,
                                 char* out_json, int out_cap,
                                 char* err_out, int err_cap) {
    return plugin_probe_impl(h, path, trusted, true, out_json, out_cap,
                             err_out, err_cap);
}

int auradsp_plugin_slot_load(auradsp_handle h, int slot, const char* path, const char* plugin_id) {
    return plugin_slot_load_impl(h, slot, path, plugin_id, nullptr, false);
}

int auradsp_plugin_slot_load_trusted(auradsp_handle h, int slot, const char* path,
                                     const char* plugin_id,
                                     const auradsp_plugin_trusted_identity* trusted) {
    return plugin_slot_load_impl(h, slot, path, plugin_id, trusted, true);
}

int auradsp_plugin_slot_unload(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    host->unloadPluginSlot((size_t)slot);
    return 1;
}

int auradsp_plugin_slot_load_async(auradsp_handle h, int slot, const char* path, const char* plugin_id) {
    return plugin_slot_load_async_impl(h, slot, path, plugin_id, nullptr, false);
}

int auradsp_plugin_slot_load_async_trusted(auradsp_handle h, int slot, const char* path,
                                           const char* plugin_id,
                                           const auradsp_plugin_trusted_identity* trusted) {
    return plugin_slot_load_async_impl(h, slot, path, plugin_id, trusted, true);
}

int auradsp_plugin_slot_unload_async(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    return host->submitSlotUnloadAsync((size_t)slot) ? 1 : 0;
}

int auradsp_plugin_slot_task_state(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    return host->slotTaskState((size_t)slot);
}

int auradsp_plugin_slot_set_bypass(auradsp_handle h, int slot, int bypass) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    host->setBypassSlot((size_t)slot, bypass != 0);
    return 1;
}

int auradsp_plugin_slot_get_bypass(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 1;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 1;
    return host->isBypassedSlot((size_t)slot) ? 1 : 0;
}

uint32_t auradsp_plugin_slot_get_latency(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    return host->getLatencySlot((size_t)slot);
}

int auradsp_plugin_slot_get_status(auradsp_handle h, int slot, char* out_json, int max_len) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || !out_json || max_len <= 1 || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    std::string json = host->getStatusJsonSlot((size_t)slot);
    if (json.length() >= (size_t)max_len) {
        memcpy(out_json, json.data(), (size_t)(max_len - 1));
        out_json[max_len - 1] = '\0';
        return max_len - 1;
    }
    memcpy(out_json, json.data(), json.length());
    out_json[json.length()] = '\0';
    return (int)json.length();
}

int auradsp_plugin_slot_show_editor(auradsp_handle h, int slot, const char* title) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
#ifdef AURADSP_NO_PLUGIN_EDITOR
    (void)h; (void)slot; (void)title;
    return 0;
#else
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    return host->showEditorSlot((size_t)slot, title ? title : "") ? 1 : 0;
#endif
}

int auradsp_plugin_slot_close_editor(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
#ifdef AURADSP_NO_PLUGIN_EDITOR
    (void)h; (void)slot;
    return 0;
#else
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    host->closeEditorSlot((size_t)slot);
    return 1;
#endif
}

int auradsp_plugin_slot_is_editor_open(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
#ifdef AURADSP_NO_PLUGIN_EDITOR
    (void)h; (void)slot;
    return 0;
#else
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    return host->isEditorOpenSlot((size_t)slot) ? 1 : 0;
#endif
}

int auradsp_plugin_slot_save_preset(auradsp_handle h, int slot, const char* path) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || !path || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    return host->savePresetSlot((size_t)slot, path) ? 1 : 0;
}

int auradsp_plugin_slot_load_preset(auradsp_handle h, int slot, const char* path) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || !path || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    return host->loadPresetSlot((size_t)slot, path) ? 1 : 0;
}

int auradsp_plugin_slot_set_insert_stage(auradsp_handle h, int slot, int stage) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    host->setInsertStageSlot((size_t)slot, stage);
    return 1;
}

int auradsp_plugin_slot_get_insert_stage(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 3;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 3;
    return host->getInsertStageSlot((size_t)slot);
}

int auradsp_plugin_slot_set_channels(auradsp_handle h, int slot, int mask) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0;
    host->setChannelMaskSlot((size_t)slot, (uint32_t)mask);
    return 1;
}

int auradsp_plugin_slot_get_channels(auradsp_handle h, int slot) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0xFF;
    auto* host = plugin_host(h);
    if (!host || slot < 0 ||
        slot >= (int)auradsp::PluginHostManager::kMaxPluginSlots) return 0xFF;
    return (int)host->getChannelMaskSlot((size_t)slot);
}

/* RV27-B-01：以下 legacy 单槽包装全部转调已套守卫的 slot_* 入口，
 * 不再重复套守卫（嵌套计数虽无害，但无必要）。 */
int auradsp_plugin_load(auradsp_handle h, const char* path, const char* plugin_id) {
    return auradsp_plugin_slot_load(h, 0, path, plugin_id);
}

int auradsp_plugin_unload(auradsp_handle h) {
    return auradsp_plugin_slot_unload(h, 0);
}

int auradsp_plugin_set_bypass(auradsp_handle h, int bypass) {
    return auradsp_plugin_slot_set_bypass(h, 0, bypass);
}

int auradsp_plugin_get_bypass(auradsp_handle h) {
    return auradsp_plugin_slot_get_bypass(h, 0);
}

uint32_t auradsp_plugin_get_latency(auradsp_handle h) {
    return auradsp_plugin_slot_get_latency(h, 0);
}

int auradsp_plugin_get_status(auradsp_handle h, char* out_json, int max_len) {
    return auradsp_plugin_slot_get_status(h, 0, out_json, max_len);
}

int auradsp_plugin_set_pdc(auradsp_handle h, int enable) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    if (!h || !h->plugin.chain) return 0;
    h->plugin.chain->setPdc(enable != 0);
    return 1;
}

int auradsp_plugin_get_pdc(auradsp_handle h) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    if (!h || !h->plugin.chain) return 0;
    return h->plugin.chain->pdc() ? 1 : 0;
}

/* 链级启用开关（VB 多总线按路插件处理）：关闭 = 该 handle 上全部插件
 * （含 PDC）不进音频路径，槽位挂载状态保留、厂商 DSP 不受影响。
 * 原子布尔，桥控制线程调用安全（音频线程 acquire 读）。 */
int auradsp_plugin_chain_set_enabled(auradsp_handle h, int enabled) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    if (!h || !h->plugin.chain) return 0;
    h->plugin.chain->setEnabled(enabled != 0);
    return 1;
}

int auradsp_plugin_chain_get_enabled(auradsp_handle h) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    if (!h || !h->plugin.chain) return 0;
    return h->plugin.chain->enabled() ? 1 : 0;
}

uint32_t auradsp_plugin_get_total_latency(auradsp_handle h) {
    ControlCallGuard guard(h);
    if (!guard.ok()) return 0;
    if (!h || !h->plugin.chain) return 0;
    return h->plugin.chain->totalLatency();
}

} // extern "C"
