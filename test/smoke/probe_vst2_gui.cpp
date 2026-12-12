/*
 * probe_vst2_gui.cpp — 编辑器 GUI 门禁探针（插件侧，VST2；源自编辑器 P0 探针）。
 *
 * 按仓库夹具 gain_vst2.cpp 的净室头（Xaymar）口径实现：宿主回调
 * 绊线（version 2400 + vendor "AuraDSP"，用修正签名重解释回调）
 * 之外加编辑器面：
 *   EDITOR_GET_RECT → 280x160；
 *   EDITOR_OPEN(ptr) → ptr 按 Linux 惯例携带父窗口的 X11 Window：
 *     插件以自己的 X 连接在其下建子窗口（WM_NAME =
 *     "ProbeVST2EditorChild"，橙色），映射并 flush；
 *   EDITOR_CLOSE → 销毁子窗口、关连接；
 *   EDITOR_KEEP_ALIVE → 泵自家连接事件。
 */
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>

#include "x11_min.h"

#include "vst2/vst.h"

namespace {

// X 错误处理（TST1-58）：默认 handler 遇 BadWindow 直接 exit 宿主。
extern "C" {
typedef int (*ProbeXErrorHandler)(Display*, void*);
ProbeXErrorHandler XSetErrorHandler(ProbeXErrorHandler handler);
int XSync(Display* dpy, int discard);
}
std::atomic<bool> g_xError{false};
int probeXError(Display*, void*) {
    g_xError.store(true);
    std::fprintf(stderr, "[probe-vst2-gui] X error (ignored)\n");
    return 0;
}
void installXErrorHandler() {
    static std::atomic<bool> installed{false};
    if (!installed.exchange(true)) XSetErrorHandler(&probeXError);
}

// 实例状态（TST1-58）：旧实现 effect/窗口全在全局单例，第二个实例
// VSTPluginMain 覆盖第一个的状态。effect_internal 指向本结构。
struct Probe {
    vst_effect_t effect = {};
    Display* dpy = nullptr;
    Window win = 0;
    vst_rect_t rect = {0, 0, 160, 280};  // top, left, bottom, right
    ~Probe() { closeWindow(); }
    void closeWindow() {
        if (dpy) {
            if (win) XDestroyWindow(dpy, win);
            XCloseDisplay(dpy);
            dpy = nullptr;
            win = 0;
        }
    }
};

Probe* selfOf(vst_effect_t* effect) {
    return effect ? static_cast<Probe*>(effect->effect_internal) : nullptr;
}

intptr_t VST_FUNCTION_INTERFACE control(vst_effect_t* effect, int32_t opcode,
                                        int32_t index, intptr_t value, void* ptr,
                                        float opt) {
    (void)index;
    (void)value;
    (void)opt;
    Probe* self = selfOf(effect);
    if (!self) return VST_STATUS_FALSE;
    switch (opcode) {
        case VST_EFFECT_OPCODE_DESTROY:
            delete self;  // 析构关窗口/连接；effect 随实例一并释放
            return VST_STATUS_TRUE;
        case VST_EFFECT_OPCODE_EDITOR_GET_RECT:
            if (ptr) {
                *static_cast<vst_rect_t**>(ptr) = &self->rect;
                return VST_STATUS_TRUE;
            }
            return VST_STATUS_FALSE;
        case VST_EFFECT_OPCODE_EDITOR_OPEN: {
            if (!ptr) return VST_STATUS_FALSE;
            self->closeWindow();  // 重入 EDITOR_OPEN 先销毁旧窗口/连接
            installXErrorHandler();
            g_xError.store(false);
            Window parent = static_cast<Window>(reinterpret_cast<uintptr_t>(ptr));
            self->dpy = XOpenDisplay(nullptr);
            if (!self->dpy) return VST_STATUS_FALSE;
            self->win = XCreateSimpleWindow(self->dpy, parent, 0, 0, 280, 160, 0,
                                            0xff8800, 0xff8800);
            XStoreName(self->dpy, self->win, "ProbeVST2EditorChild");
            XSelectInput(self->dpy, self->win, ExposureMask | StructureNotifyMask);
            XMapWindow(self->dpy, self->win);
            XSync(self->dpy, 0);
            if (g_xError.load()) {
                self->closeWindow();
                return VST_STATUS_FALSE;
            }
            std::fprintf(stderr,
                         "[probe-vst2-gui] editorOpen: child=%lu in parent=%lu\n",
                         static_cast<unsigned long>(self->win),
                         static_cast<unsigned long>(parent));
            return VST_STATUS_TRUE;
        }
        case VST_EFFECT_OPCODE_EDITOR_CLOSE:
            self->closeWindow();
            return VST_STATUS_TRUE;
        case VST_EFFECT_OPCODE_EDITOR_KEEP_ALIVE:
            if (self->dpy) {
                while (XPending(self->dpy) > 0) {
                    XEvent ev;
                    XNextEvent(self->dpy, &ev);
                }
            }
            return VST_STATUS_TRUE;
        default:
            return VST_STATUS_FALSE;
    }
}

void VST_FUNCTION_INTERFACE processFloat(vst_effect_t* effect,
                                         const float* const* inputs,
                                         float** outputs, int sampleFrames) {
    (void)effect;
    if (!inputs || !outputs || sampleFrames < 0) return;
    for (int ch = 0; ch < 2; ++ch) {
        if (!outputs[ch]) continue;
        if (inputs[ch]) {
            for (int i = 0; i < sampleFrames; ++i)
                outputs[ch][i] = inputs[ch][i] * 0.5f;
        } else {
            std::memset(outputs[ch], 0,
                        sizeof(float) * static_cast<size_t>(sampleFrames));
        }
    }
}

void VST_FUNCTION_INTERFACE setParameter(vst_effect_t*, uint32_t, float) {}
float VST_FUNCTION_INTERFACE getParameter(vst_effect_t*, uint32_t) { return 0.5f; }

}  // namespace

#if defined(_WIN32)
#define VST2_GUI_EXPORT __declspec(dllexport)
#else
#define VST2_GUI_EXPORT __attribute__((visibility("default")))
#endif

extern "C" VST2_GUI_EXPORT vst_effect_t* VST_FUNCTION_INTERFACE
VSTPluginMain(vst_host_callback_t callback) {
    using FixedCallback = intptr_t(VST_FUNCTION_INTERFACE*)(vst_effect_t*, int32_t,
                                                            int32_t, intptr_t, void*,
                                                            float);
    auto cb = reinterpret_cast<FixedCallback>(callback);
    bool callbackOk = false;
    if (cb) {
        const intptr_t version =
            cb(nullptr, VST_HOST_OPCODE_VST_VERSION, 0, 0, nullptr, 0.0f);
        char vendor[64] = {};
        const intptr_t got =
            cb(nullptr, VST_HOST_OPCODE_VENDOR_NAME, 0, 64, vendor, 0.0f);
        callbackOk = (version == 2400) && (got == VST_STATUS_TRUE) &&
                     (std::strcmp(vendor, "AuraDSP") == 0);
    }
    if (!callbackOk) return nullptr;

    Probe* probe = new Probe();
    vst_effect_t& e = probe->effect;
    e.magic_number = static_cast<int32_t>(VST_MAGICNUMBER);
    e.control = &control;
    e.set_parameter = &setParameter;
    e.get_parameter = &getParameter;
    e.num_programs = 1;
    e.num_params = 1;
    e.num_inputs = 2;
    e.num_outputs = 2;
    e.flags = VST_EFFECT_FLAG_SUPPORTS_FLOAT | VST_EFFECT_FLAG_EDITOR;
    e.effect_internal = probe;
    e.unique_id = static_cast<int32_t>(VST_FOURCC('A', 'u', 'r', 'a'));
    e.version = 1000;
    e.process_float = &processFloat;
    return &e;
}
