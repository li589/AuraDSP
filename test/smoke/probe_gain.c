// 门禁资产：最小 CLAP 插件（smoke_linux_plugin_host 现场编译）。
// 固定增益 0.5 的立体声直通处理，用于验证 Linux 进程内宿主的
// 扫描/加载/process 全链。实现 CLAP 1.2 的必需面：
// entry/factory/descriptor + plugin 的 init/destroy/activate/
// deactivate/process 与 audio-ports 扩展（1 入 1 出立体声）。
// 起源：二期 P0 探针的同名资产，探针通过后转正为门禁资产。
#include <clap/clap.h>

#include <stdlib.h>
#include <string.h>

static const clap_plugin_descriptor_t kDesc = {
    .clap_version = CLAP_VERSION_INIT,
    .id = "com.auradsp.probe.gain",
    .name = "Probe Gain",
    .vendor = "AuraDSP Probe",
    .url = "",
    .manual_url = "",
    .support_url = "",
    .version = "1.0.0",
    .description = "Fixed 0.5 gain (P0 probe)",
    .features = (const char *[]){CLAP_PLUGIN_FEATURE_AUDIO_EFFECT,
                                 CLAP_PLUGIN_FEATURE_STEREO, NULL},
};

typedef struct {
    clap_plugin_t plugin;
    const clap_host_t *host;
    float gain;
} probe_plugin_t;

static bool probe_init(const clap_plugin_t *plugin) {
    (void)plugin;
    return true;
}

static void probe_destroy(const clap_plugin_t *plugin) {
    if (plugin) free((void *)plugin->plugin_data);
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
    if (!plugin || !plugin->plugin_data || !process)
        return CLAP_PROCESS_ERROR;
    probe_plugin_t *p = (probe_plugin_t *)plugin->plugin_data;
    if (process->audio_inputs_count < 1 || process->audio_outputs_count < 1 ||
        !process->audio_inputs || !process->audio_outputs) {
        return CLAP_PROCESS_ERROR;
    }
    const clap_audio_buffer_t *in = &process->audio_inputs[0];
    clap_audio_buffer_t *out = &process->audio_outputs[0];
    if (!in->data32 || !out->data32) return CLAP_PROCESS_ERROR;
    const uint32_t n = process->frames_count;
    for (uint32_t ch = 0; ch < in->channel_count && ch < out->channel_count;
         ++ch) {
        const float *src = in->data32[ch];
        float *dst = out->data32[ch];
        if (!src || !dst) continue;
        for (uint32_t i = 0; i < n; ++i) dst[i] = src[i] * p->gain;
    }
    return CLAP_PROCESS_CONTINUE;
}

static const void *probe_get_extension(const clap_plugin_t *plugin,
                                       const char *id);

static const clap_plugin_audio_ports_t kAudioPorts = {
    .count = NULL,
    .get = NULL,
};

static uint32_t ports_count(const clap_plugin_t *plugin, bool is_input) {
    (void)plugin;
    (void)is_input;
    return 1;
}

static bool ports_get(const clap_plugin_t *plugin, uint32_t index,
                      bool is_input, clap_audio_port_info_t *info) {
    (void)plugin;
    if (index != 0 || !info) return false;
    info->id = 0;
    info->channel_count = 2;
    info->flags = CLAP_AUDIO_PORT_IS_MAIN;
    info->port_type = CLAP_PORT_STEREO;
    info->in_place_pair = is_input ? CLAP_INVALID_ID : 0;
    strncpy(info->name, is_input ? "in" : "out", sizeof(info->name) - 1);
    info->name[sizeof(info->name) - 1] = '\0';  // strncpy 不保证 NUL（TST1-58）
    return true;
}

static const clap_plugin_audio_ports_t kPortsImpl = {.count = ports_count,
                                                     .get = ports_get};

static const void *probe_get_extension(const clap_plugin_t *plugin,
                                       const char *id) {
    (void)plugin;
    if (id && strcmp(id, CLAP_EXT_AUDIO_PORTS) == 0) return &kPortsImpl;
    (void)kAudioPorts;
    return NULL;
}

static void probe_on_main_thread(const clap_plugin_t *plugin) {
    (void)plugin;
}

static const clap_plugin_t *factory_create(const clap_host_t *host,
                                           const char *plugin_id) {
    if (!plugin_id || strcmp(plugin_id, kDesc.id) != 0) return NULL;
    probe_plugin_t *p = (probe_plugin_t *)calloc(1, sizeof(probe_plugin_t));
    if (!p) return NULL;
    p->host = host;
    p->gain = 0.5f;
    p->plugin.desc = &kDesc;
    p->plugin.plugin_data = p;
    p->plugin.init = probe_init;
    p->plugin.destroy = probe_destroy;
    p->plugin.activate = probe_activate;
    p->plugin.deactivate = probe_deactivate;
    p->plugin.start_processing = NULL;
    p->plugin.stop_processing = NULL;
    p->plugin.reset = probe_reset;
    p->plugin.process = probe_process;
    p->plugin.get_extension = probe_get_extension;
    p->plugin.on_main_thread = probe_on_main_thread;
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

static bool entry_init(const char *plugin_path) {
    (void)plugin_path;
    return true;
}

static void entry_deinit(void) {}

static const void *entry_get_factory(const char *factory_id) {
    if (factory_id && strcmp(factory_id, CLAP_PLUGIN_FACTORY_ID) == 0)
        return &kFactory;
    return NULL;
}

CLAP_EXPORT const clap_plugin_entry_t clap_entry = {
    .clap_version = CLAP_VERSION_INIT,
    .init = entry_init,
    .deinit = entry_deinit,
    .get_factory = entry_get_factory,
};
