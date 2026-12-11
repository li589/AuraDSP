// 手测资产：最小 CLAP 插件，初始化（entry->init）故意卡住 >3s。
//
// 用途（2026-12-11）：B 项「预检超时弹框」端到端实物。
// 预检路径 = 外部宿主 plugin_host_x64 的 queryMetadata → queryClapMetadata
// → clap_entry->init() + get_factory + get_plugin_descriptor（**不含实例
// plugin->init()**）。因此要触发 probe-timeout，雷必须埋在 entry->init()，
// 而不是实例 init/activate/process。
//
// 设计取舍：
//   - 卡顿时长默认 5s（> 预检 3s 超时，确保必超时），可由环境变量
//     AURADSP_PROBE_STALL_MS 覆盖（便于调参/恢复测试）。
//   - 卡顿是「有限睡眠」而非死循环：超时后宿主会 killHostOnTimeout 杀掉
//     该宿主进程，不影响主程序；下次新宿主进程会重新走一遍，可反复手测。
//     有限睡眠也保证单独加载（例如在 REAPER 里直接挂）不会永久挂死。
//   - get_factory/get_plugin_count/get_plugin_descriptor 行为正常，确保
//     「预检能识别这是一个插件」这一点不被卡顿掩盖——正是「插件本身没坏，
//     只是初始化慢」的场景。
#include <clap/clap.h>

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
static void probe_stall_sleep_ms(uint32_t ms) { Sleep((DWORD)ms); }
#else
#include <time.h>
static void probe_stall_sleep_ms(uint32_t ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (long)(ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}
#endif

static uint32_t probe_stall_ms(void) {
    const char *env = getenv("AURADSP_PROBE_STALL_MS");
    if (env && env[0]) {
        long v = strtol(env, NULL, 10);
        if (v > 0 && v < 600000) return (uint32_t)v;
    }
    return 5000;  // 默认 5s：> 预检 3s，保证触发 probe-timeout 弹框。
}

static const clap_plugin_descriptor_t kDesc = {
    .clap_version = CLAP_VERSION_INIT,
    .id = "com.auradsp.probe.stall",
    .name = "Probe Stall (init hang)",
    .vendor = "AuraDSP Probe",
    .url = "",
    .manual_url = "",
    .support_url = "",
    .version = "1.0.0",
    .description = "Hangs in entry->init to trigger probe-timeout dialog",
    .features = (const char *[]){CLAP_PLUGIN_FEATURE_AUDIO_EFFECT,
                                 CLAP_PLUGIN_FEATURE_STEREO, NULL},
};

typedef struct {
    clap_plugin_t plugin;
    const clap_host_t *host;
} probe_plugin_t;

static bool probe_init(const clap_plugin_t *plugin) {
    (void)plugin;
    return true;
}

static void probe_destroy(const clap_plugin_t *plugin) {
    free((void *)plugin->plugin_data);
}

static bool probe_activate(const clap_plugin_t *plugin, double sample_rate,
                           uint32_t min_frames, uint32_t max_frames) {
    (void)plugin;
    (void)sample_rate;
    (void)min_frames;
    (void)max_frames;
    return true;
}

static void probe_deactivate(const clap_plugin_t *plugin) { (void)plugin; }

static void probe_reset(const clap_plugin_t *plugin) { (void)plugin; }

static clap_process_status probe_process(const clap_plugin_t *plugin,
                                         const clap_process_t *process) {
    (void)plugin;
    if (process->audio_inputs_count > 0 && process->audio_outputs_count > 0) {
        const clap_audio_buffer_t *in = &process->audio_inputs[0];
        clap_audio_buffer_t *out = &process->audio_outputs[0];
        const uint32_t n = process->frames_count;
        for (uint32_t ch = 0; ch < in->channel_count && ch < out->channel_count;
             ++ch) {
            const float *src = in->data32[ch];
            float *dst = out->data32[ch];
            if (!src || !dst) continue;
            for (uint32_t i = 0; i < n; ++i) dst[i] = src[i];
        }
    }
    return CLAP_PROCESS_CONTINUE;
}

static uint32_t ports_count(const clap_plugin_t *plugin, bool is_input) {
    (void)plugin;
    (void)is_input;
    return 1;
}

static bool ports_get(const clap_plugin_t *plugin, uint32_t index,
                      bool is_input, clap_audio_port_info_t *info) {
    (void)plugin;
    if (index != 0) return false;
    info->id = 0;
    info->channel_count = 2;
    info->flags = CLAP_AUDIO_PORT_IS_MAIN;
    info->port_type = CLAP_PORT_STEREO;
    info->in_place_pair = is_input ? CLAP_INVALID_ID : 0;
    strncpy(info->name, is_input ? "in" : "out", sizeof(info->name) - 1);
    return true;
}

static const void *plugin_get_extension(const clap_plugin_t *plugin,
                                        const char *id) {
    (void)plugin;
    if (strcmp(id, CLAP_EXT_AUDIO_PORTS) == 0) {
        static const clap_plugin_audio_ports_t kPorts = {
            .count = ports_count,
            .get = ports_get,
        };
        return &kPorts;
    }
    return NULL;
}

static void plugin_on_main_thread(const clap_plugin_t *plugin) { (void)plugin; }

static const clap_plugin_t *factory_create(const clap_host_t *host,
                                           const char *plugin_id) {
    if (!plugin_id || strcmp(plugin_id, kDesc.id) != 0) return NULL;
    probe_plugin_t *p = (probe_plugin_t *)calloc(1, sizeof(probe_plugin_t));
    if (!p) return NULL;
    p->host = host;
    p->plugin.desc = &kDesc;
    p->plugin.plugin_data = p;
    p->plugin.init = &probe_init;
    p->plugin.destroy = &probe_destroy;
    p->plugin.activate = &probe_activate;
    p->plugin.deactivate = &probe_deactivate;
    p->plugin.reset = &probe_reset;
    p->plugin.process = &probe_process;
    p->plugin.get_extension = &plugin_get_extension;
    p->plugin.on_main_thread = &plugin_on_main_thread;
    return &p->plugin;
}

static uint32_t factory_count(const struct clap_plugin_factory *factory) {
    (void)factory;
    return 1;
}

static const clap_plugin_descriptor_t *factory_desc(
    const struct clap_plugin_factory *factory, uint32_t index) {
    (void)factory;
    return index == 0 ? &kDesc : NULL;
}

static const clap_plugin_t *factory_create_wrapped(
    const struct clap_plugin_factory *factory, const clap_host_t *host,
    const char *plugin_id) {
    (void)factory;
    return factory_create(host, plugin_id);
}

static const clap_plugin_factory_t kFactory = {
    .get_plugin_count = factory_count,
    .get_plugin_descriptor = factory_desc,
    .create_plugin = factory_create_wrapped,
};

// 雷点：入口初始化故意卡住 > 预检超时（默认 5s）。
// 预检 queryClapMetadata 在无同进程活会话时必调 entry->init()，此处睡满后
// 再返回 true，使「识别插件」与「识别得慢」两件事同时发生。
static bool entry_init(const char *plugin_path) {
    (void)plugin_path;
    probe_stall_sleep_ms(probe_stall_ms());
    return true;
}

static void entry_deinit(void) {}

static const void *entry_get_factory(const char *factory_id) {
    if (strcmp(factory_id, CLAP_PLUGIN_FACTORY_ID) == 0) return &kFactory;
    return NULL;
}

CLAP_EXPORT const clap_plugin_entry_t clap_entry = {
    .clap_version = CLAP_VERSION_INIT,
    .init = entry_init,
    .deinit = entry_deinit,
    .get_factory = entry_get_factory,
};
