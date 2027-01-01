/*
 * projectm_bridge.cpp - libprojectM v4 C-ABI bridge.
 *
 * Ownership model (amended 2026-11-23, wiring round W3): the bridge
 * OWNS its OpenGL context. The original contract required the caller
 * to present an identical GL context on the creating thread, which a
 * Dart/Flutter host can never do (Flutter owns its context privately),
 * so no host could ever create an instance. The bridge now runs a
 * dedicated render thread holding a hidden WGL context (Windows);
 * every projectM/GL call happens on that thread. All exports are
 * thread-safe and may be called from any host thread:
 *
 *   create/destroy/load_preset/resize - posted to the render thread
 *       and completed synchronously (control operations).
 *   feed_pcm - validated on the caller thread, then queued (bounded,
 *       oldest dropped) for the render thread to add before a frame.
 *   render_pixels - copies the newest completed frame out of a
 *       double buffer; never blocks on GL. Returns -3 while no frame
 *       has been produced yet.
 *
 * Non-Windows platforms: Android is supported since 2026-12-04 by an
 * EGL/GLES3 platform layer (same file, __ANDROID__ branch) and is built
 * with vendor/libprojectm/source as a static library. Other platforms
 * still report the core unavailable (-2 / nullptr).
 */
#include "projectm_bridge_api.h"

#include <projectM-4/audio.h>
#include <projectM-4/callbacks.h>
#include <projectM-4/core.h>
#include <projectM-4/parameters.h>
#include <projectM-4/render_opengl.h>

#if defined(_WIN32)
#include <windows.h>
#include <GL/gl.h>
#elif defined(__ANDROID__)
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#elif defined(__linux__)
#include <GL/gl.h>
#include <GL/glx.h>
#endif

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <fstream>
#include <functional>
#include <future>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

/* GL platform layer availability: WGL on Windows, EGL/GLES3 on Android, GLX on Linux. */
#if defined(_WIN32) || defined(__ANDROID__) || defined(__linux__)
#define AURADSP_PM_HAS_GL_PLATFORM 1
#else
#define AURADSP_PM_HAS_GL_PLATFORM 0
#endif

namespace {

constexpr int kMaxPcmFrames = 2048;
constexpr size_t kMaxQueuedPcmChunks = 8;

#if defined(_WIN32)

// ---------------------------------------------------------------------------
// Hidden-window WGL context, owned by the render thread.
// ---------------------------------------------------------------------------
struct WglContext {
    HWND hwnd = nullptr;
    HDC hdc = nullptr;
    HGLRC rc = nullptr;

    bool init(int width, int height) {
        static std::once_flag class_once;
        std::call_once(class_once, [] {
            WNDCLASSW wc{};
            wc.style = CS_OWNDC;
            wc.lpfnWndProc = DefWindowProcW;
            wc.hInstance = GetModuleHandleW(nullptr);
            wc.lpszClassName = L"AuraDSPProjectMBridge";
            RegisterClassW(&wc);
        });
        hwnd = CreateWindowExW(0, L"AuraDSPProjectMBridge", L"",
                               WS_POPUP, 0, 0, width, height, nullptr,
                               nullptr, GetModuleHandleW(nullptr), nullptr);
        if (hwnd == nullptr) return false;
        hdc = GetDC(hwnd);
        if (hdc == nullptr) {
            destroy();
            return false;
        }

        PIXELFORMATDESCRIPTOR pfd{};
        pfd.nSize = sizeof(pfd);
        pfd.nVersion = 1;
        pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL |
                      PFD_DOUBLEBUFFER;
        pfd.iPixelType = PFD_TYPE_RGBA;
        pfd.cColorBits = 32;
        pfd.cDepthBits = 24;
        const int fmt = ChoosePixelFormat(hdc, &pfd);
        if (fmt == 0 || !SetPixelFormat(hdc, fmt, &pfd)) {
            destroy();
            return false;
        }

        // Bootstrap context, then try a 3.3 core context (libprojectM
        // 4.x targets GL 3.3); fall back to the bootstrap context.
        // [审查 L16 2026-11-25] init 中途失败一律先 destroy() 再返回：
        // 此前各失败点直接 return，已建的 HWND/HDC（及末步的 rc）
        // 全部漏释放；destroy() 按成员判空收尾且把字段清零，可重入。
        HGLRC bootstrap = wglCreateContext(hdc);
        if (bootstrap == nullptr) {
            destroy();
            return false;
        }
        if (!wglMakeCurrent(hdc, bootstrap)) {
            wglDeleteContext(bootstrap);
            destroy();
            return false;
        }
        using CreateAttribsFn = HGLRC(WINAPI*)(HDC, HGLRC, const int*);
        auto create_attribs = reinterpret_cast<CreateAttribsFn>(
            wglGetProcAddress("wglCreateContextAttribsARB"));
        rc = bootstrap;
        if (create_attribs != nullptr) {
            const int attribs[] = {0x2091, 3,   // WGL_CONTEXT_MAJOR_VERSION_ARB
                                   0x2092, 3,   // WGL_CONTEXT_MINOR_VERSION_ARB
                                   0x9126, 0x1, // WGL_CONTEXT_PROFILE_MASK_ARB = core
                                   0};
            HGLRC core = create_attribs(hdc, nullptr, attribs);
            if (core != nullptr) {
                wglMakeCurrent(nullptr, nullptr);
                wglDeleteContext(bootstrap);
                rc = core;
            }
        }
        if (!wglMakeCurrent(hdc, rc)) {
            destroy();
            return false;
        }
        // Leave no GL context sticky on the render thread; callers bind via WglContextScope.
        wglMakeCurrent(nullptr, nullptr);
        return true;
    }

    void resize_window(int width, int height) {
        if (hwnd != nullptr) {
            SetWindowPos(hwnd, nullptr, 0, 0, width, height,
                         SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
        }
    }

    void destroy() {
        if (rc != nullptr) {
            wglMakeCurrent(nullptr, nullptr);
            wglDeleteContext(rc);
            rc = nullptr;
        }
        if (hwnd != nullptr) {
            if (hdc != nullptr) ReleaseDC(hwnd, hdc);
            DestroyWindow(hwnd);
            hwnd = nullptr;
            hdc = nullptr;
        }
    }
};

// One render thread alternates context-local GL state.
class WglContextScope {
public:
    explicit WglContextScope(const WglContext& ctx)
        : prev_dc_(wglGetCurrentDC()),
          prev_rc_(wglGetCurrentContext()),
          bound_(ctx.hdc != nullptr && ctx.rc != nullptr &&
                 wglMakeCurrent(ctx.hdc, ctx.rc) != FALSE) {}

    ~WglContextScope() {
        if (bound_) wglMakeCurrent(prev_dc_, prev_rc_);
    }

    explicit operator bool() const { return bound_; }

    WglContextScope(const WglContextScope&) = delete;
    WglContextScope& operator=(const WglContextScope&) = delete;
    WglContextScope(WglContextScope&&) = delete;
    WglContextScope& operator=(WglContextScope&&) = delete;

private:
    HDC prev_dc_;
    HGLRC prev_rc_;
    bool bound_;
};

#elif defined(__ANDROID__)

// ---------------------------------------------------------------------------
// EGL/GLES3 offscreen context, owned by the render thread. A 16x16 pbuffer
// keeps the context current-capable; projectM renders into its own FBO, so
// the surface is never presented.
// ---------------------------------------------------------------------------
struct EglContext {
    EGLDisplay display = EGL_NO_DISPLAY;
    EGLContext context = EGL_NO_CONTEXT;
    EGLSurface surface = EGL_NO_SURFACE;
    EGLConfig config = nullptr;
    bool initialized = false;

    bool init(int /*width*/, int /*height*/) {
        display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        if (display == EGL_NO_DISPLAY) return false;
        if (!eglInitialize(display, nullptr, nullptr)) {
            destroy();
            return false;
        }
        initialized = true;
        const EGLint cfg_attribs[] = {
            EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
            EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
            EGL_RED_SIZE, 8,
            EGL_GREEN_SIZE, 8,
            EGL_BLUE_SIZE, 8,
            EGL_ALPHA_SIZE, 8,
            EGL_DEPTH_SIZE, 24,
            EGL_NONE};
        EGLint num_configs = 0;
        if (!eglChooseConfig(display, cfg_attribs, &config, 1, &num_configs) ||
            num_configs < 1) {
            destroy();
            return false;
        }
        const EGLint ctx_attribs[] = {EGL_CONTEXT_CLIENT_VERSION, 3,
                                      EGL_NONE};
        context = eglCreateContext(display, config, EGL_NO_CONTEXT,
                                   ctx_attribs);
        if (context == EGL_NO_CONTEXT) {
            destroy();
            return false;
        }
        const EGLint pb_attribs[] = {EGL_WIDTH, 16, EGL_HEIGHT, 16,
                                     EGL_NONE};
        surface = eglCreatePbufferSurface(display, config, pb_attribs);
        if (surface == EGL_NO_SURFACE) {
            destroy();
            return false;
        }
        if (!eglMakeCurrent(display, surface, surface, context)) {
            destroy();
            return false;
        }
        // Leave no GL context sticky on the render thread; callers bind via EglContextScope.
        eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        return true;
    }

    // Offscreen rendering: the FBO owns the frame size.
    void resize_window(int /*width*/, int /*height*/) {}

    void destroy() {
        if (display != EGL_NO_DISPLAY && initialized) {
            eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                           EGL_NO_CONTEXT);
            if (surface != EGL_NO_SURFACE) {
                eglDestroySurface(display, surface);
            }
            if (context != EGL_NO_CONTEXT) {
                eglDestroyContext(display, context);
            }
            eglTerminate(display);
        }
        initialized = false;
        display = EGL_NO_DISPLAY;
        context = EGL_NO_CONTEXT;
        surface = EGL_NO_SURFACE;
        config = nullptr;
    }
};

class EglContextScope {
public:
    explicit EglContextScope(const EglContext& ctx)
        : display_(ctx.display),
          bound_(ctx.display != EGL_NO_DISPLAY && ctx.initialized &&
                 ctx.surface != EGL_NO_SURFACE &&
                 ctx.context != EGL_NO_CONTEXT &&
                 eglMakeCurrent(ctx.display, ctx.surface, ctx.surface,
                                ctx.context) != EGL_FALSE) {}

    ~EglContextScope() {
        if (bound_) {
            eglMakeCurrent(display_, EGL_NO_SURFACE, EGL_NO_SURFACE,
                           EGL_NO_CONTEXT);
        }
    }

    explicit operator bool() const { return bound_; }

    EglContextScope(const EglContextScope&) = delete;
    EglContextScope& operator=(const EglContextScope&) = delete;
    EglContextScope(EglContextScope&&) = delete;
    EglContextScope& operator=(EglContextScope&&) = delete;

private:
    EGLDisplay display_;
    bool bound_;
};

#endif  // _WIN32 / __ANDROID__

#if defined(__linux__) && !defined(__ANDROID__)

// ---------------------------------------------------------------------------
// GLX offscreen context, owned by the render thread.
// （Android 的 clang 同样定义 __linux__，必须显式排除，否则
//  Android 构建会把 GLX/X11 段一并编进来——J9 定罪 2026-12-09。）
// ---------------------------------------------------------------------------
struct GlxContext {
    Display* display = nullptr;
    GLXContext context = nullptr;
    GLXPixmap pixmap = 0;
    Pixmap x_pixmap = 0;
    bool initialized = false;

    bool init(int /*width*/, int /*height*/) {
        display = XOpenDisplay(nullptr);
        if (display == nullptr) return false;

        static int visual_attribs[] = {
            GLX_X_RENDERABLE, True,
            GLX_DRAWABLE_TYPE, GLX_PIXMAP_BIT,
            GLX_RENDER_TYPE, GLX_RGBA_BIT,
            GLX_X_VISUAL_TYPE, GLX_TRUE_COLOR,
            GLX_RED_SIZE, 8,
            GLX_GREEN_SIZE, 8,
            GLX_BLUE_SIZE, 8,
            GLX_ALPHA_SIZE, 8,
            GLX_DEPTH_SIZE, 24,
            None
        };

        int fbcount = 0;
        GLXFBConfig* fbc = glXChooseFBConfig(display, DefaultScreen(display),
                                              visual_attribs, &fbcount);
        if (fbc == nullptr || fbcount < 1) {
            destroy();
            return false;
        }

        XVisualInfo* vi = glXGetVisualFromFBConfig(display, fbc[0]);
        if (vi == nullptr) {
            XFree(fbc);
            destroy();
            return false;
        }

        x_pixmap = XCreatePixmap(display, RootWindow(display, vi->screen),
                                  16, 16, vi->depth);
        if (x_pixmap == 0) {
            XFree(vi);
            XFree(fbc);
            destroy();
            return false;
        }

        pixmap = glXCreatePixmap(display, fbc[0], x_pixmap, nullptr);
        if (pixmap == 0) {
            // WIN-100：释放后清零，否则 destroy() 二次 XFreePixmap。
            XFreePixmap(display, x_pixmap);
            x_pixmap = 0;
            XFree(vi);
            XFree(fbc);
            destroy();
            return false;
        }

        using CreateContextAttribsFn = GLXContext(*)(Display*, GLXFBConfig, GLXContext, Bool, const int*);
        auto create_context_attribs = reinterpret_cast<CreateContextAttribsFn>(
            glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glXCreateContextAttribsARB")));

        if (create_context_attribs != nullptr) {
            int context_attribs[] = {
                GLX_CONTEXT_MAJOR_VERSION_ARB, 3,
                GLX_CONTEXT_MINOR_VERSION_ARB, 3,
                GLX_CONTEXT_PROFILE_MASK_ARB, GLX_CONTEXT_CORE_PROFILE_BIT_ARB,
                None
            };
            context = create_context_attribs(display, fbc[0], nullptr, True, context_attribs);
        }

        if (context == nullptr) {
            context = glXCreateContext(display, vi, nullptr, True);
        }

        XFree(vi);
        XFree(fbc);

        if (context == nullptr) {
            destroy();
            return false;
        }

        if (!glXMakeCurrent(display, pixmap, context)) {
            destroy();
            return false;
        }

        glXMakeCurrent(display, None, nullptr);
        initialized = true;
        return true;
    }

    void resize_window(int /*width*/, int /*height*/) {}

    void destroy() {
        if (display != nullptr) {
            glXMakeCurrent(display, None, nullptr);
            if (pixmap != 0) {
                glXDestroyPixmap(display, pixmap);
                pixmap = 0;
            }
            if (x_pixmap != 0) {
                XFreePixmap(display, x_pixmap);
                x_pixmap = 0;
            }
            if (context != nullptr) {
                glXDestroyContext(display, context);
                context = nullptr;
            }
            XCloseDisplay(display);
            display = nullptr;
        }
        initialized = false;
    }
};

class GlxContextScope {
public:
    explicit GlxContextScope(const GlxContext& ctx)
        : display_(ctx.display),
          drawable_(ctx.pixmap),
          bound_(ctx.display != nullptr && ctx.initialized &&
                 ctx.pixmap != 0 && ctx.context != nullptr &&
                 glXMakeCurrent(ctx.display, ctx.pixmap, ctx.context)) {}

    ~GlxContextScope() {
        if (bound_) {
            glXMakeCurrent(display_, None, nullptr);
        }
    }

    explicit operator bool() const { return bound_; }

    GlxContextScope(const GlxContextScope&) = delete;
    GlxContextScope& operator=(const GlxContextScope&) = delete;
    GlxContextScope(GlxContextScope&&) = delete;
    GlxContextScope& operator=(GlxContextScope&&) = delete;

private:
    Display* display_;
    GLXDrawable drawable_;
    bool bound_;
};

#endif  // __linux__ && !__ANDROID__

#if AURADSP_PM_HAS_GL_PLATFORM
#if defined(_WIN32)
using PlatformGlContext = WglContext;
using PlatformGlContextScope = WglContextScope;
#elif defined(__ANDROID__)
using PlatformGlContext = EglContext;
using PlatformGlContextScope = EglContextScope;
#elif defined(__linux__)
using PlatformGlContext = GlxContext;
using PlatformGlContextScope = GlxContextScope;
#endif
#endif

// ---------------------------------------------------------------------------
// FBO entry points: <GL/gl.h> on Windows is GL 1.1 only, so the
// framebuffer-object functions are loaded once from the driver.
// projectm_opengl_render_frame() targets the default framebuffer,
// whose back buffer is not reliably readable for a hidden window
// (glReadPixels -> GL_INVALID_OPERATION); render_frame_fbo() into
// our own FBO is the reliable readback path.
// ---------------------------------------------------------------------------
// FBO constants (absent from the GL 1.1 Windows header; values are
// fixed by the OpenGL specification).
#ifndef GL_FRAMEBUFFER
#define GL_FRAMEBUFFER 0x8D40
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_DEPTH_ATTACHMENT 0x8D00
#define GL_RENDERBUFFER 0x8D41
#define GL_DEPTH_COMPONENT24 0x81A6
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_RGBA8 0x8058
#endif

using GlGenFramebuffersFn = void (*)(GLsizei, GLuint*);
using GlBindFramebufferFn = void (*)(GLenum, GLuint);
using GlFramebufferTexture2DFn = void (*)(GLenum, GLenum, GLenum, GLuint, GLint);
using GlDeleteFramebuffersFn = void (*)(GLsizei, const GLuint*);
using GlGenRenderbuffersFn = void (*)(GLsizei, GLuint*);
using GlBindRenderbufferFn = void (*)(GLenum, GLuint);
using GlRenderbufferStorageFn = void (*)(GLenum, GLenum, GLsizei, GLsizei);
using GlFramebufferRenderbufferFn = void (*)(GLenum, GLenum, GLenum, GLuint);
using GlDeleteRenderbuffersFn = void (*)(GLsizei, const GLuint*);
using GlCheckFramebufferStatusFn = GLenum (*)(GLenum);

struct FboGl {
    GlGenFramebuffersFn gen_fbo = nullptr;
    GlBindFramebufferFn bind_fbo = nullptr;
    GlFramebufferTexture2DFn fbo_texture = nullptr;
    GlDeleteFramebuffersFn del_fbo = nullptr;
    GlGenRenderbuffersFn gen_rb = nullptr;
    GlBindRenderbufferFn bind_rb = nullptr;
    GlRenderbufferStorageFn rb_storage = nullptr;
    GlFramebufferRenderbufferFn fbo_rb = nullptr;
    GlDeleteRenderbuffersFn del_rb = nullptr;
    GlCheckFramebufferStatusFn check_fbo = nullptr;
    bool ready = false;

    bool load() {
        if (ready) return true;
#if defined(__ANDROID__)
        // GLES3 exposes the FBO entry points directly; they are linked.
        gen_fbo = glGenFramebuffers;
        bind_fbo = glBindFramebuffer;
        fbo_texture = glFramebufferTexture2D;
        del_fbo = glDeleteFramebuffers;
        gen_rb = glGenRenderbuffers;
        bind_rb = glBindRenderbuffer;
        rb_storage = glRenderbufferStorage;
        fbo_rb = glFramebufferRenderbuffer;
        del_rb = glDeleteRenderbuffers;
        check_fbo = glCheckFramebufferStatus;
#elif defined(__linux__)
        gen_fbo = reinterpret_cast<GlGenFramebuffersFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glGenFramebuffers")));
        bind_fbo = reinterpret_cast<GlBindFramebufferFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glBindFramebuffer")));
        fbo_texture = reinterpret_cast<GlFramebufferTexture2DFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glFramebufferTexture2D")));
        del_fbo = reinterpret_cast<GlDeleteFramebuffersFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glDeleteFramebuffers")));
        gen_rb = reinterpret_cast<GlGenRenderbuffersFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glGenRenderbuffers")));
        bind_rb = reinterpret_cast<GlBindRenderbufferFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glBindRenderbuffer")));
        rb_storage = reinterpret_cast<GlRenderbufferStorageFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glRenderbufferStorage")));
        fbo_rb = reinterpret_cast<GlFramebufferRenderbufferFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glFramebufferRenderbuffer")));
        del_rb = reinterpret_cast<GlDeleteRenderbuffersFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glDeleteRenderbuffers")));
        check_fbo = reinterpret_cast<GlCheckFramebufferStatusFn>(glXGetProcAddressARB(reinterpret_cast<const GLubyte*>("glCheckFramebufferStatus")));
#else
        gen_fbo = reinterpret_cast<GlGenFramebuffersFn>(wglGetProcAddress("glGenFramebuffers"));
        bind_fbo = reinterpret_cast<GlBindFramebufferFn>(wglGetProcAddress("glBindFramebuffer"));
        fbo_texture = reinterpret_cast<GlFramebufferTexture2DFn>(wglGetProcAddress("glFramebufferTexture2D"));
        del_fbo = reinterpret_cast<GlDeleteFramebuffersFn>(wglGetProcAddress("glDeleteFramebuffers"));
        gen_rb = reinterpret_cast<GlGenRenderbuffersFn>(wglGetProcAddress("glGenRenderbuffers"));
        bind_rb = reinterpret_cast<GlBindRenderbufferFn>(wglGetProcAddress("glBindRenderbuffer"));
        rb_storage = reinterpret_cast<GlRenderbufferStorageFn>(wglGetProcAddress("glRenderbufferStorage"));
        fbo_rb = reinterpret_cast<GlFramebufferRenderbufferFn>(wglGetProcAddress("glFramebufferRenderbuffer"));
        del_rb = reinterpret_cast<GlDeleteRenderbuffersFn>(wglGetProcAddress("glDeleteRenderbuffers"));
        check_fbo = reinterpret_cast<GlCheckFramebufferStatusFn>(wglGetProcAddress("glCheckFramebufferStatus"));
#endif
        ready = gen_fbo && bind_fbo && fbo_texture && del_fbo && gen_rb &&
                bind_rb && rb_storage && fbo_rb && del_rb && check_fbo;
        return ready;
    }
};

inline FboGl& fbo_gl() {
    static FboGl g;
    return g;
}

// Per-instance render target (render thread owned).
struct RenderTarget {
    GLuint fbo = 0;
    GLuint color_tex = 0;
    GLuint depth_rb = 0;
    int width = 0;
    int height = 0;

    bool ensure(int w, int h) {
        if (fbo != 0 && width == w && height == h) return true;
        FboGl& gl = fbo_gl();
        if (!gl.load()) return false;
        destroy();
        glGenTextures(1, &color_tex);
        glBindTexture(GL_TEXTURE_2D, color_tex);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA,
                     GL_UNSIGNED_BYTE, nullptr);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        gl.gen_rb(1, &depth_rb);
        gl.bind_rb(GL_RENDERBUFFER, depth_rb);
        gl.rb_storage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT24, w, h);
        gl.gen_fbo(1, &fbo);
        gl.bind_fbo(GL_FRAMEBUFFER, fbo);
        gl.fbo_texture(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                       color_tex, 0);
        gl.fbo_rb(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER,
                  depth_rb);
        const bool complete =
            gl.check_fbo(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
        gl.bind_fbo(GL_FRAMEBUFFER, 0);
        if (!complete) {
            destroy();
            return false;
        }
        width = w;
        height = h;
        return true;
    }

    void destroy() {
        FboGl& gl = fbo_gl();
        if (fbo != 0 && gl.del_fbo) gl.del_fbo(1, &fbo);
        if (depth_rb != 0 && gl.del_rb) gl.del_rb(1, &depth_rb);
        if (color_tex != 0) glDeleteTextures(1, &color_tex);
        fbo = 0;
        depth_rb = 0;
        color_tex = 0;
        width = 0;
        height = 0;
    }
};

struct PcmChunk {
    std::vector<float> samples;  // interleaved
    int frames_per_channel = 0;
    int channels = 2;
};

struct FrameStore {
    std::mutex mtx;
    std::vector<uint8_t> front;  // newest complete frame (RGBA8)
    bool has_frame = false;
};

}  // namespace

struct auradsp_projectm_context {
    projectm_handle pm = nullptr;
    /* [审查 L16 2026-11-25] width/height 由调用线程写（create/resize）、
     * 渲染线程读（render/render_pixels）：改 atomic 消除形式数据竞争，
     * 读写点均为隐式 load/store、调用形态不变。 */
    std::atomic<int> width{0};
    std::atomic<int> height{0};
    float fps = 60.0f;
    /* 2026-12-16：关闭预设间过渡动画（soft cut / idle 过渡）。
     * 只给「快速逐个检查预设」的宿主用（tools/probes/milkdrop 测试器）；
     * App 不开启，保留原有观感。 */
    bool no_transition = false;
    std::atomic<bool> preset_load_failed{false};
    std::mutex preset_mtx;
    uint64_t next_preset_request = 0;
    uint64_t latest_preset_request = 0;
    uint64_t completed_preset_request = 0;
    int latest_preset_status = 1;
    /* PM-1 follow-up: short history of recent completions (ring, 4 deep).
     * A single completed slot is not enough: the automatic restoration
     * supersedes AND completes within milliseconds, erasing the failed
     * request's terminal status before its caller can poll it. Guarded
     * by preset_mtx like the other preset fields. */
    uint64_t completion_ids[4] = {};
    int completion_status[4] = {};
    int completion_cursor = 0;
    bool preset_render_blocked = false;
    bool preset_restoration_required = false;
    /* PM-1: nonzero while an automatic restoration load (posted after a
     * latest-request failure on a contaminated preset) is in flight.
     * Guarded by preset_mtx like the other preset fields. */
    uint64_t restoration_request_id = 0;
    std::string current_preset_path;

    // Caller-thread side state.
    std::mutex pcm_mtx;
    std::deque<PcmChunk> pcm_queue;
    FrameStore frames;

#if AURADSP_PM_HAS_GL_PLATFORM
    PlatformGlContext gl;  // render-thread owned
    RenderTarget target;
#endif
    std::chrono::steady_clock::time_point next_frame_due{};
    /* Render-thread owned readback buffer. The render loop reads pixels into
     * this and only swaps it into frames.front when publishing, so instead of
     * allocating one full RGBA buffer per frame (0.88 MB at 640×360, 30×/s,
     * landing in shared system memory on an iGPU) the same storage is reused
     * until the geometry changes. */
    std::vector<uint8_t> readback;
    /* Vertical-flip row scratch, render-thread only. Sized to the current
     * stride; reusing it removes one allocation per rendered frame. */
    std::vector<uint8_t> flip_row;
    std::atomic<bool> gl_ready{false};
    std::atomic<bool> active{true};
    std::atomic<bool> render_blocked{false};
    std::atomic<bool> teardown_requested{false};
    std::atomic<bool> teardown_in_progress{false};
    std::mutex render_state_mtx;
    uint64_t render_generation = 0;
};

namespace {

void on_preset_load_failed(const char* preset_filename, const char* message,
                           void* user_data) {
    auto* ctx = static_cast<auradsp_projectm_context*>(user_data);
    if (ctx != nullptr) {
        ctx->preset_load_failed.store(true, std::memory_order_release);
    }
    // 2026-12-14：此前这个回调把 message 整个丢弃，只剩一个 bool，
    // 于是「预设加载/着色器编译失败」在日志里完全不可见——表现就是
    // 过渡动画之后一片漆黑，无法定位。这里把 projectM 的原始错误
    // 原样打到 stderr（该桥没有引入 ALOG 宏，stderr 在 Windows/Linux
    // 都能被启动器与控制台捕获）。
    std::fprintf(stderr,
                 "[projectm-bridge] preset load FAILED: %s\n"
                 "                  file: %s\n",
                 message != nullptr ? message : "(no message)",
                 preset_filename != nullptr ? preset_filename : "(no filename)");
    std::fflush(stderr);
}

// ---------------------------------------------------------------------------
// Render thread: one per process, started lazily by the first create.
// Owns every GL context and every projectM instance.
// ---------------------------------------------------------------------------
class RenderThread {
public:
    static RenderThread& instance() {
        static RenderThread rt;
        return rt;
    }

    // Run fn on the render thread and wait for its result.
    template <typename T>
    T run_sync(std::function<T()> fn) {
        ensure_started();
        auto task = std::make_shared<std::packaged_task<T()>>(std::move(fn));
        auto fut = task->get_future();
        {
            std::lock_guard<std::mutex> lock(mtx_);
            queue_.push_back([task] { (*task)(); });
        }
        cv_.notify_one();
        return fut.get();
    }

    void post(std::function<void()> fn) {
        ensure_started();
        {
            std::lock_guard<std::mutex> lock(mtx_);
            queue_.push_back(std::move(fn));
        }
        cv_.notify_one();
    }

    void wake() {
        {
            std::lock_guard<std::mutex> lock(mtx_);
            wakeup_requested_ = true;
        }
        cv_.notify_one();
    }

    void register_ctx(const std::shared_ptr<auradsp_projectm_context>& ctx) {
        {
            std::lock_guard<std::mutex> lock(mtx_);
            contexts_.push_back(ctx);
            wakeup_requested_ = true;
        }
        cv_.notify_one();
    }

    void unregister_ctx(const std::shared_ptr<auradsp_projectm_context>& ctx) {
        std::lock_guard<std::mutex> lock(mtx_);
        contexts_.erase(std::remove(contexts_.begin(), contexts_.end(), ctx),
                        contexts_.end());
    }

    std::shared_ptr<auradsp_projectm_context> acquire(
        auradsp_projectm_t handle, bool require_ready) {
        if (handle == nullptr) return nullptr;
        std::lock_guard<std::mutex> lock(mtx_);
        for (const auto& ctx : contexts_) {
            if (ctx.get() != handle) continue;
            if (ctx->teardown_requested.load(std::memory_order_acquire)) {
                return nullptr;
            }
            if (require_ready &&
                !ctx->gl_ready.load(std::memory_order_acquire)) {
                return nullptr;
            }
            return ctx;
        }
        return nullptr;
    }

    std::shared_ptr<auradsp_projectm_context> find_registered(
        auradsp_projectm_t handle) {
        if (handle == nullptr) return nullptr;
        std::lock_guard<std::mutex> lock(mtx_);
        for (const auto& ctx : contexts_) {
            if (ctx.get() == handle) return ctx;
        }
        return nullptr;
    }

private:
    RenderThread() = default;

    static bool is_runnable(
        const std::shared_ptr<auradsp_projectm_context>& ctx) {
        return ctx &&
               !ctx->teardown_requested.load(std::memory_order_acquire) &&
               ctx->gl_ready.load(std::memory_order_acquire) &&
               ctx->active.load(std::memory_order_acquire) &&
               !ctx->render_blocked.load(std::memory_order_acquire);
    }

    void ensure_started() {
        std::call_once(start_once_, [this] {
            thread_ = std::thread([this] { loop(); });
            thread_.detach();
        });
    }

    void loop() {
        for (;;) {
            std::deque<std::function<void()>> tasks;
            std::vector<std::shared_ptr<auradsp_projectm_context>> ctxs;
            {
                std::unique_lock<std::mutex> lock(mtx_);
                while (queue_.empty() && !wakeup_requested_) {
                    bool has_runnable = false;
                    auto earliest =
                        (std::chrono::steady_clock::time_point::max)();
                    for (const auto& ctx : contexts_) {
                        if (!is_runnable(ctx)) continue;
                        has_runnable = true;
                        if (ctx->next_frame_due < earliest) {
                            earliest = ctx->next_frame_due;
                        }
                    }
                    if (!has_runnable) {
                        cv_.wait(lock, [this] {
                            return !queue_.empty() || wakeup_requested_;
                        });
                    } else {
                        const auto now = std::chrono::steady_clock::now();
                        if (now >= earliest) break;
                        if (cv_.wait_until(lock, earliest, [this] {
                                return !queue_.empty() || wakeup_requested_;
                            }) ||
                            std::chrono::steady_clock::now() >= earliest) {
                            break;
                        }
                    }
                }
                wakeup_requested_ = false;
                tasks.swap(queue_);
                ctxs = contexts_;
            }
            for (auto& t : tasks) t();
            tasks.clear();
            for (const auto& ctx : ctxs) {
                if (!is_runnable(ctx)) continue;
                const auto frame_start = std::chrono::steady_clock::now();
                if (frame_start < ctx->next_frame_due) continue;
                render_one(ctx.get());
                const double fps =
                    (std::isfinite(ctx->fps) && ctx->fps > 0.0f) ? ctx->fps
                                                                 : 60.0;
                const auto period = std::chrono::duration_cast<
                    std::chrono::steady_clock::duration>(
                    std::chrono::duration<double>(1.0 / fps));
                const auto frame_end = std::chrono::steady_clock::now();
                ctx->next_frame_due =
                    (std::max)(frame_end, frame_start + period);
            }
        }
    }

    // Render-thread only.
    void render_one(auradsp_projectm_context* ctx) {
#if AURADSP_PM_HAS_GL_PLATFORM
        {
            std::lock_guard<std::mutex> lock(ctx->preset_mtx);
            if (ctx->preset_render_blocked) return;
        }
        PlatformGlContextScope gl_scope(ctx->gl);
        if (!gl_scope) return;
        uint64_t render_generation = 0;
        {
            std::lock_guard<std::mutex> lock(ctx->render_state_mtx);
            if (!ctx->active.load(std::memory_order_acquire)) return;
            render_generation = ++ctx->render_generation;
        }
        try {
            // Drain queued PCM first so the frame reacts to fresh audio.
            for (;;) {
                PcmChunk chunk;
                {
                    std::lock_guard<std::mutex> lock(ctx->pcm_mtx);
                    if (ctx->pcm_queue.empty()) break;
                    chunk = std::move(ctx->pcm_queue.front());
                    ctx->pcm_queue.pop_front();
                }
                const projectm_channels ch =
                    chunk.channels == 1 ? PROJECTM_MONO : PROJECTM_STEREO;
                projectm_pcm_add_float(
                    ctx->pm, chunk.samples.data(),
                    static_cast<unsigned int>(chunk.frames_per_channel), ch);
            }
            // Bounded drain: prevents an infinite hang on driver/context loss.
            for (int err_drain = 0; err_drain < 16 && glGetError() != GL_NO_ERROR;
                 ++err_drain) {
            }
            // Snapshot the size once per frame: resize() writes
            // width/height from the caller thread, and sizing the
            // pixel buffer from one read but reading pixels with
            // another could overrun the buffer mid-resize.
            const int w = ctx->width;
            const int h = ctx->height;
            if (w <= 0 || h <= 0) return;
            if (!ctx->target.ensure(w, h)) return;
            projectm_opengl_render_frame_fbo(
                ctx->pm, static_cast<uint32_t>(ctx->target.fbo));
            const size_t need = static_cast<size_t>(w) * h * 4;
            const size_t stride = static_cast<size_t>(w) * 4;
            /* Reuse the render-thread readback buffer (see ctx->readback).
             * Only resized when the geometry actually changes, so steady-state
             * rendering performs no per-frame pixel-buffer allocation. */
            if (ctx->readback.size() != need) ctx->readback.resize(need);
            uint8_t* pixels = ctx->readback.data();
            GLint old_alignment = 4;
            glGetIntegerv(GL_PACK_ALIGNMENT, &old_alignment);
            glPixelStorei(GL_PACK_ALIGNMENT, 1);
            fbo_gl().bind_fbo(GL_FRAMEBUFFER, ctx->target.fbo);
#if defined(_WIN32)
            // Desktop GL names the FBO color attachment explicitly; GLES3's
            // default read buffer for a bound FBO is already attachment 0.
            glReadBuffer(GL_COLOR_ATTACHMENT0);
#endif
            glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
            glPixelStorei(GL_PACK_ALIGNMENT, old_alignment);
            fbo_gl().bind_fbo(GL_FRAMEBUFFER, 0);
            if (glGetError() == GL_NO_ERROR) {
                // GL readback is bottom-row-first; the delivered
                // frame contract is top-left origin (image APIs),
                // so flip rows here on the render thread. The row
                // scratch is a member too: a local vector here cost
                // one allocation per frame.
                if (ctx->flip_row.size() != stride) {
                    ctx->flip_row.resize(stride);
                }
                uint8_t* row = ctx->flip_row.data();
                for (int y = 0; y < h / 2; ++y) {
                    uint8_t* a = pixels + stride * y;
                    uint8_t* b = pixels + stride * (h - 1 - y);
                    std::memcpy(row, a, stride);
                    std::memcpy(a, b, stride);
                    std::memcpy(b, row, stride);
                }
                {
                    std::lock_guard<std::mutex> lock(ctx->render_state_mtx);
                    if (!ctx->active.load(std::memory_order_acquire) ||
                        render_generation != ctx->render_generation) {
                        return;
                    }
                    std::lock_guard<std::mutex> frames_lock(ctx->frames.mtx);
                    /* Publish by swapping storage, never by copying: the
                     * buffer the consumer already finished with comes back
                     * to ctx->readback and is reused for the next
                     * glReadPixels. Both sides are sized to `need`, so in
                     * steady state no pixel buffer is allocated at all —
                     * only a geometry change resizes. */
                    if (ctx->frames.front.size() != need) {
                        ctx->frames.front.resize(need);
                    }
                    std::swap(ctx->frames.front, ctx->readback);
                    ctx->frames.has_frame = true;
                }
            }
        } catch (...) {
            // A render failure must not kill the render thread; the
            // instance simply stops producing frames and the host
            // falls back via its availability checks.
        }
#else
        (void)ctx;
#endif
    }

    std::once_flag start_once_;
    std::thread thread_;
    std::mutex mtx_;
    std::condition_variable cv_;
    std::deque<std::function<void()>> queue_;
    std::vector<std::shared_ptr<auradsp_projectm_context>> contexts_;
    bool wakeup_requested_ = false;
};

}  // namespace

AURADSP_PROJECTM_EXPORT auradsp_projectm_t
    auradsp_projectm_create(int width, int height, float fps) {
    return auradsp_projectm_create_with_activity(width, height, fps, 1);
}

/* 2026-12-16：带「关闭过渡动画」选项的创建入口。
 * no_transition != 0 时把 soft cut 设为 0、预设时长设极大、关掉 hard cut，
 * 于是加载预设后立刻显示目标画面（不必等约 2 秒的淡入）。
 * 给 tools/probes/milkdrop 测试器用；App 走原 create 保留观感。 */
AURADSP_PROJECTM_EXPORT auradsp_projectm_t
    auradsp_projectm_create_ex(int width, int height, float fps,
                               int no_transition) {
    auradsp_projectm_t h = auradsp_projectm_create(width, height, fps);
    if (h != nullptr && no_transition != 0) {
        auto* raw = static_cast<auradsp_projectm_context*>(h);
        raw->no_transition = true;
        // 实例已按原配置建好，这里补设一次（渲染线程安全：projectM 的
        // 这些 setter 只写标量配置，下一次 PerFrameUpdate 即生效）。
        RenderThread::instance().run_sync<int>([raw] {
            PlatformGlContextScope gl_scope(raw->gl);
            if (!gl_scope || raw->pm == nullptr) return 0;
            projectm_set_soft_cut_duration(raw->pm, 0.0);
            projectm_set_preset_duration(raw->pm, 1.0e9);
            projectm_set_hard_cut_enabled(raw->pm, false);
            return 1;
        });
    }
    return h;
}

AURADSP_PROJECTM_EXPORT auradsp_projectm_t
    auradsp_projectm_create_with_activity(int width, int height, float fps,
                                          int active) {
    if (active != 0 && active != 1) return nullptr;
    if (width <= 0) width = 1280;
    if (height <= 0) height = 720;
    if (!std::isfinite(fps) || fps <= 0.0f) fps = 60.0f;
#if !AURADSP_PM_HAS_GL_PLATFORM
    (void)width; (void)height; (void)fps; (void)active;
    return nullptr;  // No GL platform layer (WGL / EGL / GLX) in this build.
#else
    auto ctx = std::make_shared<auradsp_projectm_context>();
    if (!ctx) return nullptr;
    ctx->width = width;
    ctx->height = height;
    ctx->fps = fps;
    ctx->active.store(active != 0, std::memory_order_release);
    RenderThread::instance().register_ctx(ctx);
    const bool ok = RenderThread::instance().run_sync<bool>([ctx] {
        try {
            if (!ctx->gl.init(ctx->width, ctx->height)) return false;
            PlatformGlContextScope gl_scope(ctx->gl);
            if (!gl_scope) return false;
            ctx->pm = projectm_create();
            if (ctx->pm == nullptr) return false;
            projectm_set_window_size(ctx->pm,
                                     static_cast<size_t>(ctx->width),
                                     static_cast<size_t>(ctx->height));
            const float clamped_fps = (std::min)(ctx->fps, 1000.0f);
            projectm_set_fps(
                ctx->pm, static_cast<int32_t>(std::lround(clamped_fps)));
            // 2026-12-16：允许宿主关闭预设间过渡动画。
            // 建立实例时 projectM 默认有 soft cut（淡入淡出）与 idle 过渡，
            // 快速切换预设逐个检查时非常费时（每个预设要等约 2 秒）。设为 0
            // 后立即切到目标预设画面。App 侧不开启（保留观感），只给测试器用。
            if (ctx->no_transition) {
                projectm_set_soft_cut_duration(ctx->pm, 0.0);
                projectm_set_preset_duration(ctx->pm, 1.0e9);
                projectm_set_hard_cut_enabled(ctx->pm, false);
            }
            projectm_set_preset_switch_failed_event_callback(
                ctx->pm, on_preset_load_failed, ctx.get());
            ctx->next_frame_due = std::chrono::steady_clock::now();
            ctx->gl_ready.store(true, std::memory_order_release);
            return true;
        } catch (...) {
            return false;
        }
    });
    if (!ok) {
        RenderThread::instance().unregister_ctx(ctx);
        ctx->teardown_requested.store(true, std::memory_order_release);
        ctx->active.store(false, std::memory_order_release);
        ctx->gl_ready.store(false, std::memory_order_release);
        RenderThread::instance().run_sync<bool>([ctx] {
            if (ctx->pm != nullptr || ctx->target.fbo != 0) {
                PlatformGlContextScope gl_scope(ctx->gl);
                if (ctx->pm != nullptr) {
                    try {
                        projectm_set_preset_switch_failed_event_callback(
                            ctx->pm, nullptr, nullptr);
                        projectm_destroy(ctx->pm);
                    } catch (...) {
                    }
                    ctx->pm = nullptr;
                }
                ctx->target.destroy();
            }
            ctx->gl.destroy();
            return true;
        });
        return nullptr;
    }
    return static_cast<auradsp_projectm_t>(ctx.get());
#endif
}

AURADSP_PROJECTM_EXPORT int
    auradsp_projectm_destroy(auradsp_projectm_t handle) {
    if (handle == nullptr) return 0;
#if !AURADSP_PM_HAS_GL_PLATFORM
    return 0;
#else
    auto ctx = RenderThread::instance().find_registered(handle);
    if (!ctx) return 0;
    {
        std::lock_guard<std::mutex> lock(ctx->render_state_mtx);
        ctx->teardown_requested.store(true, std::memory_order_release);
        ctx->gl_ready.store(false, std::memory_order_release);
        ctx->active.store(false, std::memory_order_release);
        ++ctx->render_generation;
    }
    if (ctx->teardown_in_progress.exchange(true, std::memory_order_acq_rel)) {
        return -3;
    }
    const bool ok = RenderThread::instance().run_sync<bool>([ctx] {
        try {
            if (ctx->pm != nullptr || ctx->target.fbo != 0) {
                PlatformGlContextScope gl_scope(ctx->gl);
                if (ctx->pm != nullptr) {
                    projectm_set_preset_switch_failed_event_callback(
                        ctx->pm, nullptr, nullptr);
                    projectm_destroy(ctx->pm);
                    ctx->pm = nullptr;
                }
                ctx->target.destroy();
            }
            ctx->gl.destroy();
        } catch (...) {
            return false;  // keep registered (with gl_ready=false) for retry
        }
        return true;
    });
    ctx->teardown_in_progress.store(false, std::memory_order_release);
    if (!ok) {
        return -3;
    }
    RenderThread::instance().unregister_ctx(ctx);
    return 0;
#endif
}

AURADSP_PROJECTM_EXPORT int
    auradsp_projectm_resize(auradsp_projectm_t handle, int width,
                            int height) {
    if (handle == nullptr || width <= 0 || height <= 0) return -1;
#if !AURADSP_PM_HAS_GL_PLATFORM
    return -2;
#else
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/true);
    if (!ctx) return -2;
    ctx->width = width;
    ctx->height = height;
    {
        std::lock_guard<std::mutex> lock(ctx->frames.mtx);
        ctx->frames.has_frame = false;  // size changed; drop stale frame
        ctx->frames.front.clear();
    }
    const std::weak_ptr<auradsp_projectm_context> weak_ctx = ctx;
    RenderThread::instance().post([weak_ctx, width, height] {
        auto c = weak_ctx.lock();
        if (!c || c->teardown_requested.load(std::memory_order_acquire) ||
            !c->gl_ready.load(std::memory_order_acquire) ||
            c->pm == nullptr) {
            return;
        }
        PlatformGlContextScope gl_scope(c->gl);
        if (!gl_scope) return;
        try {
            c->gl.resize_window(width, height);
            projectm_set_window_size(c->pm, static_cast<size_t>(width),
                                     static_cast<size_t>(height));
        } catch (...) {
        }
    });
    return 0;
#endif
}

AURADSP_PROJECTM_EXPORT int
    auradsp_projectm_set_active(auradsp_projectm_t handle, int active) {
    if (handle == nullptr || (active != 0 && active != 1)) return -1;
#if !AURADSP_PM_HAS_GL_PLATFORM
    return -2;
#else
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/true);
    if (!ctx) return -2;
    {
        std::lock_guard<std::mutex> lock(ctx->render_state_mtx);
        if (ctx->teardown_requested.load(std::memory_order_acquire) ||
            !ctx->gl_ready.load(std::memory_order_acquire)) {
            return -2;
        }
        ctx->active.store(active != 0, std::memory_order_release);
        if (!active) ++ctx->render_generation;
    }
    if (active != 0) RenderThread::instance().wake();
    return 0;
#endif
}

AURADSP_PROJECTM_EXPORT int
    auradsp_projectm_get_width(auradsp_projectm_t handle) {
    if (handle == nullptr) return 0;
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/false);
    return ctx ? ctx->width.load(std::memory_order_acquire) : 0;
}

AURADSP_PROJECTM_EXPORT int
    auradsp_projectm_get_height(auradsp_projectm_t handle) {
    if (handle == nullptr) return 0;
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/false);
    return ctx ? ctx->height.load(std::memory_order_acquire) : 0;
}

AURADSP_PROJECTM_EXPORT int auradsp_projectm_feed_pcm(
    auradsp_projectm_t handle, const float* pcm, int frames_per_channel,
    int channels) {
    if (handle == nullptr || pcm == nullptr || frames_per_channel <= 0 ||
        frames_per_channel > kMaxPcmFrames ||
        (channels != 1 && channels != 2)) {
        return -1;
    }
    const size_t sample_count =
        static_cast<size_t>(frames_per_channel) * static_cast<size_t>(channels);
    for (size_t i = 0; i < sample_count; ++i) {
        if (!std::isfinite(pcm[i]) || pcm[i] < -1.0f || pcm[i] > 1.0f) {
            return -1;
        }
    }
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/true);
    if (!ctx) return -2;
    PcmChunk chunk;
    chunk.samples.assign(pcm, pcm + sample_count);
    chunk.frames_per_channel = frames_per_channel;
    chunk.channels = channels;
    {
        std::lock_guard<std::mutex> lock(ctx->pcm_mtx);
        if (ctx->pcm_queue.size() >= kMaxQueuedPcmChunks) {
            ctx->pcm_queue.pop_front();  // drop oldest under overload
        }
        ctx->pcm_queue.push_back(std::move(chunk));
    }
    return 0;
}

/* PM-1: after a latest-request failure left a contaminated preset (a
 * superseded load had already succeeded into projectM), reload the last
 * committed preset so rendering can resume. The restoration is an
 * ordinary queued request tracked via ctx->restoration_request_id; if
 * the restoration itself fails, the completion paths give up and
 * unblock rather than freezing forever (see below). */
/* Record a latest-request completion: the single-slot pair (used for
 * the pending check) plus the 4-deep history ring (used by
 * read_preset_load). Caller must hold ctx->preset_mtx. */
static void record_completion(auradsp_projectm_context* ctx, uint64_t id,
                              int status) {
    ctx->completed_preset_request = id;
    ctx->latest_preset_status = status;
    ctx->completion_ids[ctx->completion_cursor] = id;
    ctx->completion_status[ctx->completion_cursor] = status;
    ctx->completion_cursor = (ctx->completion_cursor + 1) % 4;
}

#if AURADSP_PM_HAS_GL_PLATFORM
// libprojectM's PresetFileParser opens paths with narrow std::ifstream, which
// fails on Windows for non-ASCII (e.g. Chinese) preset folder names. Read the
// file ourselves with a UTF-8 -> UTF-16 wide open and hand the bytes to
// projectm_load_preset_data instead.
static bool read_preset_file_utf8(const std::string& path,
                                  std::string& out) {
#if defined(_WIN32)
    if (path.empty()) return false;
    const int wlen = MultiByteToWideChar(
        CP_UTF8, MB_ERR_INVALID_CHARS, path.data(),
        static_cast<int>(path.size()), nullptr, 0);
    if (wlen <= 0) return false;
    std::wstring wpath(static_cast<size_t>(wlen), L'\0');
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path.data(),
                            static_cast<int>(path.size()), wpath.data(),
                            wlen) <= 0) {
        return false;
    }
    FILE* f = _wfopen(wpath.c_str(), L"rb");
    if (f == nullptr) return false;
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        return false;
    }
    const long len = ftell(f);
    if (len < 0 || static_cast<unsigned long>(len) > 0x100000ul) {
        fclose(f);
        return false;
    }
    if (fseek(f, 0, SEEK_SET) != 0) {
        fclose(f);
        return false;
    }
    out.resize(static_cast<size_t>(len));
    const size_t got = out.empty() ? 0 : fread(out.data(), 1, out.size(), f);
    fclose(f);
    return got == out.size();
#else
    std::ifstream f(path, std::ios::in | std::ios::binary);
    if (!f) return false;
    f.seekg(0, std::ios::end);
    const auto len = f.tellg();
    if (len < 0 || static_cast<unsigned long long>(len) > 0x100000ull) {
        return false;
    }
    f.seekg(0, std::ios::beg);
    out.resize(static_cast<size_t>(len));
    if (!out.empty()) f.read(out.data(), static_cast<std::streamsize>(len));
    return f.good() || f.eof();
#endif
}

static uint64_t enqueue_preset_load(
    const std::shared_ptr<auradsp_projectm_context>& ctx,
    const std::string& path, bool is_restoration);

static void post_restoration(
    const std::weak_ptr<auradsp_projectm_context>& weak_ctx,
    const std::string& restore_path) {
    auto ctx = weak_ctx.lock();
    if (!ctx || ctx->teardown_requested.load(std::memory_order_acquire) ||
        !ctx->gl_ready.load(std::memory_order_acquire)) {
        return;
    }
    (void)enqueue_preset_load(ctx, restore_path, /*is_restoration=*/true);
}

static uint64_t enqueue_preset_load(
    const std::shared_ptr<auradsp_projectm_context>& ctx,
    const std::string& path, bool is_restoration) {
    uint64_t request_id = 0;
    {
        std::lock_guard<std::mutex> lock(ctx->preset_mtx);
        if (ctx->teardown_requested.load(std::memory_order_acquire) ||
            !ctx->gl_ready.load(std::memory_order_acquire)) {
            return 0;
        }
        request_id = ++ctx->next_preset_request;
        if (request_id == 0) request_id = ++ctx->next_preset_request;
        ctx->latest_preset_request = request_id;
        ctx->latest_preset_status = 1;
        ctx->preset_render_blocked = true;
        ctx->render_blocked.store(true, std::memory_order_release);
        if (is_restoration) {
            ctx->restoration_request_id = request_id;
        }
    }
    // Only request bookkeeping runs on the caller thread. The potentially
    // expensive parse and projectM load execute on the existing render queue.
    const std::weak_ptr<auradsp_projectm_context> weak_ctx = ctx;
    RenderThread::instance().post([weak_ctx, path, request_id] {
        auto c = weak_ctx.lock();
        if (!c || c->teardown_requested.load(std::memory_order_acquire) ||
            !c->gl_ready.load(std::memory_order_acquire) ||
            c->pm == nullptr) {
            return;
        }
        PlatformGlContextScope gl_scope(c->gl);
        if (!gl_scope) {
            std::string restore_path;
            {
                std::lock_guard<std::mutex> lock(c->preset_mtx);
                if (c->latest_preset_request == request_id) {
                    record_completion(c.get(), request_id, -2);
                    if (request_id == c->restoration_request_id) {
                        /* PM-1: the restoration attempt itself failed.
                         * Give up restoring and unblock rather than
                         * freezing forever on a stale frame. */
                        c->restoration_request_id = 0;
                        c->preset_restoration_required = false;
                        c->preset_render_blocked = false;
                    } else {
                        c->preset_render_blocked =
                            c->preset_restoration_required;
                        if (c->preset_restoration_required &&
                            !c->current_preset_path.empty()) {
                            restore_path = c->current_preset_path;
                        }
                    }
                    c->render_blocked.store(c->preset_render_blocked,
                                            std::memory_order_release);
                }
            }
            if (!restore_path.empty()) {
                post_restoration(weak_ctx, restore_path);
            }
            return;
        }
        {
            std::lock_guard<std::mutex> lock(c->preset_mtx);
            if (c->latest_preset_request != request_id) return;
        }
        bool ok = false;
        try {
            c->preset_load_failed.store(false, std::memory_order_release);
            std::string preset_data;
            if (read_preset_file_utf8(path, preset_data)) {
                if (preset_data.find('\0') != std::string::npos) {
                    ok = false;
                } else {
                    projectm_load_preset_data(c->pm, preset_data.c_str(), true);
                    ok = !c->preset_load_failed.load(std::memory_order_acquire);
                }
            } else {
                projectm_load_preset_file(c->pm, path.c_str(), true);
                ok = !c->preset_load_failed.load(std::memory_order_acquire);
            }
        } catch (...) {
            ok = false;
        }
        std::string restore_path;
        {
            std::lock_guard<std::mutex> lock(c->preset_mtx);
            if (c->latest_preset_request == request_id) {
                record_completion(c.get(), request_id, ok ? 0 : -3);
                if (ok) {
                    c->current_preset_path = path;
                    c->preset_restoration_required = false;
                    c->preset_render_blocked = false;
                    c->restoration_request_id = 0;
                } else if (request_id == c->restoration_request_id) {
                    /* PM-1: the restoration attempt itself failed. Give up
                     * restoring and unblock (render whatever projectM
                     * currently holds) rather than freezing forever. */
                    c->restoration_request_id = 0;
                    c->preset_restoration_required = false;
                    c->preset_render_blocked = false;
                } else {
                    // projectM leaves its current preset unchanged on an
                    // ordinary failure. Resume only if no superseded success
                    // contaminated it; if one did, restore the committed
                    // preset (posted below, outside the lock).
                    c->preset_render_blocked =
                        c->preset_restoration_required;
                    if (c->preset_restoration_required &&
                        !c->current_preset_path.empty()) {
                        restore_path = c->current_preset_path;
                    }
                }
            } else {
                if (request_id == c->restoration_request_id) {
                    c->restoration_request_id = 0;
                }
                if (ok) {
                    // The uncancellable load succeeded after being superseded. Keep the
                    // committed path and last completed frame; only a later successful
                    // latest request may publish a path and resume rendering.
                    c->preset_restoration_required = true;
                    c->preset_render_blocked = true;
                }
            }
            c->render_blocked.store(c->preset_render_blocked,
                                    std::memory_order_release);
        }
        if (!restore_path.empty()) {
            post_restoration(weak_ctx, restore_path);
        }
    });
    return request_id;
}
#endif

AURADSP_PROJECTM_EXPORT uint64_t auradsp_projectm_request_preset_load(
    auradsp_projectm_t handle, const char* preset_path) {
    if (handle == nullptr || preset_path == nullptr ||
        preset_path[0] == '\0') {
        return 0;
    }
#if !AURADSP_PM_HAS_GL_PLATFORM
    return 0;
#else
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/true);
    if (!ctx) return 0;
    return enqueue_preset_load(ctx, std::string(preset_path),
                               /*is_restoration=*/false);
#endif
}

AURADSP_PROJECTM_EXPORT int auradsp_projectm_read_preset_load(
    auradsp_projectm_t handle, uint64_t request_id, char* current_path,
    size_t current_path_size) {
    if (handle == nullptr || request_id == 0 ||
        (current_path == nullptr && current_path_size != 0)) {
        return -1;
    }
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/true);
    if (!ctx) return -2;
    std::lock_guard<std::mutex> lock(ctx->preset_mtx);
    if (current_path != nullptr) {
        const size_t needed = ctx->current_preset_path.size() + 1;
        if (current_path_size < needed) return -1;
        std::memcpy(current_path, ctx->current_preset_path.c_str(), needed);
    }
    if (request_id > ctx->latest_preset_request) return -1;
    /* PM-1 follow-up: a request that completed as latest keeps its
     * recorded terminal status readable in the completion history even
     * after a newer request (in particular the automatic restoration)
     * supersedes and completes — otherwise callers polling their own
     * request could never observe its -3/-2 failure. */
    for (int i = 0; i < 4; ++i) {
        if (ctx->completion_ids[i] == request_id) {
            return ctx->completion_status[i];
        }
    }
    if (request_id != ctx->latest_preset_request) return -4;
    return 1;
}

AURADSP_PROJECTM_EXPORT int auradsp_projectm_load_preset(
    auradsp_projectm_t handle, const char* preset_path) {
    if (handle == nullptr || preset_path == nullptr ||
        preset_path[0] == '\0') {
        return -1;
    }
    // Compatibility for existing native callers: retain synchronous semantics,
    // but run the actual parse/load through the same queued transaction.
    const uint64_t request_id =
        auradsp_projectm_request_preset_load(handle, preset_path);
    if (request_id == 0) return -2;
    /* PM-2: bounded wait. A wedged render queue (or a lost task) must not
     * hang the calling thread forever: 10 s is far beyond any healthy
     * preset parse. On timeout the request is NOT cancelled — it stays
     * queued and may still complete in the background; its outcome
     * remains readable via auradsp_projectm_read_preset_load. */
    const auto deadline =
        std::chrono::steady_clock::now() + std::chrono::seconds(10);
    for (;;) {
        const int status =
            auradsp_projectm_read_preset_load(handle, request_id, nullptr, 0);
        if (status == 1) {
            if (std::chrono::steady_clock::now() >= deadline) return -4;
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
            continue;
        }
        return status == 0 ? 0 : -3;
    }
}

AURADSP_PROJECTM_EXPORT int auradsp_projectm_has_current_gl_context(void) {
    // Amended semantics (W3): the bridge owns the context now; this
    // reports that a built-in GL platform layer (WGL / EGL / GLX) exists.
    // Per-instance readiness is observable through create() succeeding.
#if !AURADSP_PM_HAS_GL_PLATFORM
    return 0;
#else
    return 1;
#endif
}

AURADSP_PROJECTM_EXPORT int auradsp_projectm_render_pixels(
    auradsp_projectm_t handle, uint8_t* out_rgba_pixels) {
    if (handle == nullptr || out_rgba_pixels == nullptr) return -1;
    auto ctx = RenderThread::instance().acquire(handle, /*require_ready=*/true);
    if (!ctx) return -2;
    std::lock_guard<std::mutex> lock(ctx->frames.mtx);
    if (!ctx->frames.has_frame) return -3;  // no frame produced yet
    const size_t need =
        static_cast<size_t>(ctx->width) * ctx->height * 4;
    if (ctx->frames.front.size() != need) return -3;
    std::memcpy(out_rgba_pixels, ctx->frames.front.data(), need);
    return 0;
}
