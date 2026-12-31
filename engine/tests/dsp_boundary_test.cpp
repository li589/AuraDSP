#include "engine_internal.h"
#include "dsp/dsp_mc_liveprog.h"
#include "dsp/spatial/spatial_hrtf.h"
#include "dsp/spatial/spatial_math.h"
#include "platform/port/time.h"
#include "legacy/jdsp/jdsp_header.h"
#include "legacy/jdsp/Effects/aura_eel_ram.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <climits>
#include <cmath>
#include <cstddef>
#include <cstdio>
#include <fstream>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <type_traits>
#include <vector>
#if defined(_WIN32)
#include <process.h>
#else
#include <unistd.h>
#endif

extern "C" void JamesDSPProcess(JamesDSPLib* jdsp, size_t n); /* L-5：链测试门 */
extern "C" void VTInit(VacuumTube* tube, double fs);
/* L-5（批 F）：RT 测试门的有界自旋 / 随实例复位。 */
extern "C" volatile long auraChainTestGate;
extern "C" volatile long auraChainTestGateEntered;
extern "C" volatile long auraEqTestGate;
extern "C" volatile long auraEqTestGateEntered;
/* P-089 test hook (defined in legacy convolver1D.c with C linkage). */
extern "C" int auraConvolverTestFailAfterDestructor;
extern "C" void VTProcess(VacuumTube* tube, float* left, float* right,
                          float* outLeft, float* outRight, size_t frames);
extern "C" void sf_presetreverb(sf_reverb_state_st* reverb, int rate,
                                sf_reverb_preset preset);
extern "C" void sf_advancereverb(sf_reverb_state_st* reverb, int rate,
                                 int oversamplefactor, float ertolate,
                                 float erefwet, float dry, float ereffactor,
                                 float erefwidth, float width, float wet,
                                 float wander, float bassb, float spin,
                                 float inputlpf, float basslpf,
                                 float damplpf, float outputlpf,
                                 float rt60, float delay);
extern "C" void sf_reverb_process(sf_reverb_state_st* reverb, float inputL,
                                  float inputR, float* outputL, float* outputR);

namespace {
/* PLT-02: stereoEnhancement.subband is cast to WarpedPFB* (pointer
 * fields, 8-byte alignment). The struct used to align to 4 and sit
 * at offset 4 mod 8 inside JamesDSPLib — every PFB pointer access
 * was misaligned UB. */
static_assert(alignof(stereoEnhancement) >= alignof(void*),
              "stereoEnhancement must align for WarpedPFB pointer fields");
static_assert(offsetof(JamesDSPLib, sterEnh) % alignof(void*) == 0,
              "sterEnh must sit at a pointer-aligned offset");
/* ENG-08: fields written by the RT thread and read from control/UI
 * threads (auradsp_channel_peaks) must be atomic — plain fields are
 * a formal data race (TSan) even when x86 hides it. */
static_assert(std::is_same_v<decltype(auradsp_handle_s::gate_active),
                             std::atomic<bool>>,
              "gate_active must be atomic");
static_assert(std::is_same_v<decltype(auradsp_handle_s::last_block_ch),
                             std::atomic<int>>,
              "last_block_ch must be atomic");
static_assert(std::is_same_v<decltype(auradsp_handle_s::ch_out_peak),
                             std::atomic<float>[AURADSP_CH_MAX]>,
              "ch_out_peak must be atomic");
/* ENG-09: slider register pointers are published by the control
 * thread (code load) and dereferenced only on the RT thread. */
static_assert(std::is_same_v<decltype(auradsp_handle_s::lp_slider_ptr),
                             std::atomic<float*>[64]>,
              "lp_slider_ptr must be atomic");
int failures = 0;

void Check(bool condition, const char* message) {
    if (!condition) {
        ++failures;
        std::fprintf(stderr, "FAIL: %s\n", message);
    }
}

int RunLiveProgBoundary() {
    JamesDSPGlobalMemoryAllocation();
    McLiveProgHost* host = mc_liveprog_create(48000.0f, 2);
    Check(host != nullptr, "create MC liveprog host");
    if (host) {
        const char* code = "@init\nspl0=spl0;\n@sample\nspl0=spl0*2.0;\n";
        const int loaded = mc_liveprog_load(host, code);
        Check(loaded == 1, "compile MC liveprog fixture");
        if (loaded == 1) {
            mc_liveprog_set_enabled(host, 1);
            float zeroChannels = 0.25f;
            float negativeChannels = 0.25f;
            mc_liveprog_process(host, &zeroChannels, 1, 0);
            mc_liveprog_process(host, &negativeChannels, 1, -1);
            Check(zeroChannels == 0.25f, "zero channels must not execute or stride VM");
            Check(negativeChannels == 0.25f, "negative channels must not execute or stride VM");

            const char* envCode =
                "@init\nspl0=spl0;\n@sample\n"
                "spl0=slider1; spl1=srate/48000;\n";
            const int envLoaded = mc_liveprog_load(host, envCode);
            Check(envLoaded == 1, "compile MC liveprog environment fixture");
            if (envLoaded == 1) {
                mc_liveprog_set_slider(host, 1, 0.75f);
                mc_liveprog_set_sample_rate(host, 44100.0f);
                mc_liveprog_set_channels(host, 2);
                float envBuffer[2] = {};
                mc_liveprog_process(host, envBuffer, 1, 2);
                Check(envBuffer[0] == 0.75f, "RT must consume shadow slider value");
                Check(std::fabs(envBuffer[1] - 44100.0f / 48000.0f) < 1e-6f,
                      "RT must consume shadow sample-rate value");
            }

            McLiveProgHost* initHost = mc_liveprog_create(48000.0f, 2);
            Check(initHost != nullptr, "create second MC liveprog host for @init slider test");
            if (initHost) {
                const char* initSliderCode =
                    "@init\nslider12 = 10.0;\n@slider\ns = 1.0 / slider12;\n@sample\nspl0 = s;\n";
                Check(mc_liveprog_load(initHost, initSliderCode) == 1,
                      "compile @init slider default fixture");
                mc_liveprog_set_enabled(initHost, 1);
                float initBuf[2] = {1.0f, 1.0f};
                for (int b = 0; b < 3; ++b) {
                    mc_liveprog_process(initHost, initBuf, 1, 2);
                    Check(std::fabs(initBuf[0] - 0.1f) < 1e-6f,
                          "RT must preserve @init slider defaults when untouched by host");
                }
                mc_liveprog_set_slider(initHost, 12, 4.0f);
                mc_liveprog_process(initHost, initBuf, 1, 2);
                Check(std::fabs(initBuf[0] - 0.25f) < 1e-6f,
                      "explicit host slider update must override @init default");
                mc_liveprog_destroy(initHost);
            }
        }
        mc_liveprog_destroy(host);
    }
    JamesDSPGlobalMemoryDeallocation();
    return failures;
}

int RunLiveProgCompileLockBoundary() {
    /* APP1-20 修法二（S2）：编译在 ctrl_mutex 外进行，普通 setter 不得被
     * 编译阻塞；RT 线程持续处理且输出有限。 */
    auradsp_handle h = auradsp_create(48000.0f, 480);
    Check(h != nullptr, "create handle for liveprog compile lock test");
    if (!h) return failures;

    std::string heavy = "@init\ng = 1;\n";
    for (int i = 0; i < 2000; ++i) {
        heavy += "g = sin(cos(tan(asin(acos(atan(" + std::to_string(i) +
                 "+0.5))))))*2 + sin(cos(tan(" + std::to_string(i) +
                 ")))*3 + log(exp(" + std::to_string(i) +
                 "+1))*0.5 + sqrt(abs(" + std::to_string(i) + ")+1);\n";
    }
    heavy += "@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n";

    std::atomic<bool> stop{false};
    std::atomic<bool> compiling{false};
    std::atomic<int> errors{0};
    std::mutex lat_mu;
    std::vector<double> setter_lat;
    double rt_max_ms = 0.0;

    std::thread rt([&] {
        std::vector<float> in(480 * 2, 0.1f);
        std::vector<float> out(480 * 2, 0.0f);
        while (!stop.load(std::memory_order_relaxed)) {
            const auto t0 = std::chrono::steady_clock::now();
            auradsp_process(h, in.data(), out.data(), 480);
            const double dt = std::chrono::duration<double, std::milli>(
                                  std::chrono::steady_clock::now() - t0)
                                  .count();
            if (dt > rt_max_ms) rt_max_ms = dt;
            for (float v : out) {
                if (!std::isfinite(v)) {
                    errors.fetch_add(1, std::memory_order_relaxed);
                    break;
                }
            }
        }
    });

    std::thread setter([&] {
        float v = 0.5f;
        while (!stop.load(std::memory_order_relaxed)) {
            if (!compiling.load(std::memory_order_relaxed)) {
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
                continue;
            }
            const auto t0 = std::chrono::steady_clock::now();
            const auradsp_status rc =
                auradsp_set_param(h, "liveprog.param1", &v, 4);
            const double dt = std::chrono::duration<double, std::milli>(
                                  std::chrono::steady_clock::now() - t0)
                                  .count();
            {
                std::lock_guard<std::mutex> lk(lat_mu);
                setter_lat.push_back(dt);
            }
            if (rc != AURADSP_OK)
                errors.fetch_add(1, std::memory_order_relaxed);
            std::this_thread::yield();
        }
    });

    std::thread compiler([&] {
        for (int i = 0; i < 8; ++i) {
            compiling.store(true, std::memory_order_relaxed);
            const auradsp_status rc = auradsp_set_param(
                h, "liveprog.code", heavy.data(), (uint32_t)heavy.size());
            compiling.store(false, std::memory_order_relaxed);
            if (rc != AURADSP_OK)
                errors.fetch_add(1, std::memory_order_relaxed);
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
    });

    compiler.join();
    stop.store(true, std::memory_order_relaxed);
    setter.join();
    rt.join();

    std::vector<double> sorted;
    {
        std::lock_guard<std::mutex> lk(lat_mu);
        sorted = setter_lat;
    }
    std::sort(sorted.begin(), sorted.end());
    double p99 = 0.0;
    if (!sorted.empty()) {
        size_t idx = (size_t)std::ceil(0.99 * (double)sorted.size());
        if (idx == 0) idx = 1;
        if (idx > sorted.size()) idx = sorted.size();
        p99 = sorted[idx - 1];
    }
    Check(errors.load() == 0, "liveprog compile lock: no errors/non-finite output");
    Check(sorted.size() >= 20, "liveprog compile lock: enough setter samples");
    Check(p99 <= 5.0, "liveprog compile lock: setter p99 <= 5ms during compile");
    Check(rt_max_ms < 20.0, "liveprog compile lock: RT block stays bounded");
    auradsp_destroy(h);
    return failures;
}

int RunDestroyControlBoundary() {
    /* M14 / RV27-B-01/B-07：destroy 必须等待已进入的控制调用（含等待
     * ctrl_mutex 的调用）退出后再释放句柄；destroy 开始后新到的控制
     * 调用被守卫拒绝。原 test-only 全局门已移除（生产路径不留测试
     * 分支）：主线程持 ctrl_mutex，控制线程套守卫后阻塞在锁上，
     * 轮询 ctrl_in_flight 确认其已进入，再启动 destroy。 */
    auto wait_in_flight = [](auradsp_handle hh) {
        for (int i = 0; i < 5000 &&
                        hh->ctrl_in_flight.load(std::memory_order_acquire) < 1;
             ++i) {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        return hh->ctrl_in_flight.load(std::memory_order_acquire) >= 1;
    };

    auradsp_handle h = auradsp_create(48000.0f, 480);
    Check(h != nullptr, "create handle for destroy/control race test");
    if (!h) return failures;

    h->ctrl_mutex.lock();
    std::atomic<int> setRc{-999};
    std::thread control([&] {
        int32_t channels = 2;
        setRc.store(auradsp_set_param(h, "channels.count", &channels, 4),
                    std::memory_order_release);
    });
    const bool entered = wait_in_flight(h);
    Check(entered, "control call entered guard before destroy");
    if (!entered) {
        h->ctrl_mutex.unlock();
        control.join();
        auradsp_destroy(h);
        return failures;
    }

    std::atomic<bool> destroyDone{false};
    std::thread destroyer([&] {
        auradsp_destroy(h);
        destroyDone.store(true, std::memory_order_release);
    });
    /* 等 destroying 置位：此后新到的控制调用应被守卫拒绝（不碰锁）。 */
    for (int i = 0; i < 5000 &&
                    !h->destroying.load(std::memory_order_acquire);
         ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    Check(h->destroying.load(std::memory_order_acquire),
          "destroy marked handle destroying");
    int hc = -1, ht = -1, hr = -1;
    Check(auradsp_hrtf_info(h, &hc, &ht, &hr) == AURADSP_E_STATE,
          "RV27-B-01: hrtf entry rejected once destroy started");
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    Check(!destroyDone.load(std::memory_order_acquire),
          "destroy waits for in-flight control call");
    h->ctrl_mutex.unlock();
    control.join();
    destroyer.join();
    Check(destroyDone.load(std::memory_order_acquire),
          "destroy completes after control call exits");
    Check(setRc.load(std::memory_order_acquire) == AURADSP_OK,
          "in-flight control call completes before destroy");

    /* RV27-B-01：hrtf_load 同样在守卫内——已进入（等 ctrl_mutex）时
     * destroy 必须等待；放行后 load 见 destroying 返回 E_STATE，
     * destroy 随后完成（不 UAF、不挂死）。 */
    auradsp_handle h2 = auradsp_create(48000.0f, 480);
    Check(h2 != nullptr, "create handle for destroy/hrtf race test");
    if (!h2) return failures;
    float dirs[2] = {0.0f, 0.0f};
    std::vector<float> ir(16, 0.0f);
    ir[0] = 1.0f;
    h2->ctrl_mutex.lock();
    std::atomic<int> loadRc{-999};
    std::thread loader([&] {
        loadRc.store(auradsp_hrtf_load(h2, dirs, ir.data(), ir.data(), 1, 16,
                                       48000),
                     std::memory_order_release);
    });
    Check(wait_in_flight(h2), "hrtf load entered guard before destroy");
    std::atomic<bool> destroy2Done{false};
    std::thread destroyer2([&] {
        auradsp_destroy(h2);
        destroy2Done.store(true, std::memory_order_release);
    });
    for (int i = 0; i < 5000 &&
                    !h2->destroying.load(std::memory_order_acquire);
         ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    Check(!destroy2Done.load(std::memory_order_acquire),
          "destroy waits for in-flight hrtf load");
    h2->ctrl_mutex.unlock();
    loader.join();
    destroyer2.join();
    Check(loadRc.load(std::memory_order_acquire) == AURADSP_E_STATE,
          "in-flight hrtf load refused after destroy started");
    Check(destroy2Done.load(std::memory_order_acquire),
          "destroy completes after hrtf load exits");
    return failures;
}

int RunReverbBoundary() {
    auto handle = std::make_unique<auradsp_handle_s>();
    handle->sample_rate = 48000.0f;
    handle->p.reverb_preset.store(19, std::memory_order_relaxed);
    float reverbOutput = 0.25f;
    mc_reverb_process_mc(handle.get(), &reverbOutput, 1, 2);
    Check(reverbOutput == 0.25f, "invalid MC reverb preset must bypass safely");
    handle->p.reverb_preset.store(INT_MAX, std::memory_order_relaxed);
    mc_reverb_process_mc(handle.get(), &reverbOutput, 1, 2);
    Check(reverbOutput == 0.25f, "extreme MC reverb preset must bypass safely");
    return failures;
}

int RunGateBoundary() {
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->p.gate_threshold.store(-60.0f, std::memory_order_relaxed);
    h->p.gate_attack.store(1.0f, std::memory_order_relaxed);
    h->p.gate_release.store(10.0f, std::memory_order_relaxed);
    h->p.gate_range.store(0.0f, std::memory_order_relaxed);
    h->p.gate_hold_ms.store(0.0f, std::memory_order_relaxed);
    h->p.gate_autogain.store(0, std::memory_order_relaxed);
    float io[2] = {1.0f, 1.0f};
    gate_process(h.get(), io, 1);
    Check(io[0] == 1.0f && io[1] == 1.0f,
          "gate at -60 dB threshold with unity input must pass bit-exact");
    Check(h->gr_gate.load() == 0.0f, "open gate must report 0 dB GR");
    return failures;
}

int RunDeesserBoundary() {
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->p.deesser_enable.store(1, std::memory_order_relaxed);
    h->p.deesser_freq.store(6000.0f, std::memory_order_relaxed);
    h->p.deesser_amount.store(1.0f, std::memory_order_relaxed);
    float io[2] = {1.0f, 1.0f};
    deesser_process(h.get(), io, 1);
    Check(h->deesser_env[0] > 0.0f && h->deesser_env[0] < 0.02f,
          "stereo deesser must use the 2ms smoothing increment");

    auto mc = std::make_unique<auradsp_handle_s>();
    mc->sample_rate = 48000.0f;
    mc->p.deesser_enable.store(1, std::memory_order_relaxed);
    mc->p.deesser_freq.store(6000.0f, std::memory_order_relaxed);
    mc->p.deesser_amount.store(1.0f, std::memory_order_relaxed);
    float mcIo[2] = {1.0f, 1.0f};
    deesser_process_mc(mc.get(), mcIo, 1, 2);
    Check(mc->deesser_env[0] > 0.0f && mc->deesser_env[0] < 0.02f,
          "MC deesser must use the 2ms smoothing increment");

    mc->p.deesser_amount.store(0.0f, std::memory_order_relaxed);
    float dry[2] = {0.25f, -0.5f};
    deesser_process_mc(mc.get(), dry, 1, 2);
    Check(dry[0] == 0.25f && dry[1] == -0.5f,
          "deesser amount=0 must pass bit-exact");

    /* RV22-ENG-06：stereo 路径尊重 deesser.channels 掩码。交替 ±1 是
     * 奈奎斯特高频，激活声道必被显著衰减；掩码外声道逐样本直通。 */
    auto masked = std::make_unique<auradsp_handle_s>();
    masked->sample_rate = 48000.0f;
    masked->p.deesser_enable.store(1, std::memory_order_relaxed);
    masked->p.deesser_freq.store(6000.0f, std::memory_order_relaxed);
    masked->p.deesser_amount.store(1.0f, std::memory_order_relaxed);
    constexpr int kFrames = 480;
    auto fill_alt = [](std::vector<float>& buf) {
        buf.assign(kFrames * 2, 0.0f);
        for (int i = 0; i < kFrames; ++i) {
            buf[i * 2] = (i % 2 == 0) ? 1.0f : -1.0f;
            buf[i * 2 + 1] = (i % 2 == 0) ? -1.0f : 1.0f;
        }
    };
    std::vector<float> buf;
    masked->p.deesser_channels.store(0x01, std::memory_order_relaxed);
    fill_alt(buf);
    deesser_process(masked.get(), buf.data(), kFrames);
    bool r_passthrough = true, l_attenuated = false;
    for (int i = 0; i < kFrames; ++i) {
        if (buf[i * 2 + 1] != ((i % 2 == 0) ? -1.0f : 1.0f)) r_passthrough = false;
        if (std::fabs(buf[i * 2]) < 0.9f) l_attenuated = true;
    }
    Check(r_passthrough,
          "RV22-ENG-06: stereo deesser mask=0x01 must pass R bit-exact");
    Check(l_attenuated,
          "RV22-ENG-06: stereo deesser mask=0x01 must still process L");

    masked->p.deesser_channels.store(0x02, std::memory_order_relaxed);
    fill_alt(buf);
    deesser_process(masked.get(), buf.data(), kFrames);
    bool l_passthrough = true, r_attenuated = false;
    for (int i = 0; i < kFrames; ++i) {
        if (buf[i * 2] != ((i % 2 == 0) ? 1.0f : -1.0f)) l_passthrough = false;
        if (std::fabs(buf[i * 2 + 1]) < 0.9f) r_attenuated = true;
    }
    Check(l_passthrough,
          "RV22-ENG-06: stereo deesser mask=0x02 must pass L bit-exact");
    Check(r_attenuated,
          "RV22-ENG-06: stereo deesser mask=0x02 must still process R");

    masked->p.deesser_channels.store(0x00, std::memory_order_relaxed);
    fill_alt(buf);
    const std::vector<float> before = buf;
    deesser_process(masked.get(), buf.data(), kFrames);
    Check(buf == before,
          "RV22-ENG-06: stereo deesser mask=0 must pass both bit-exact");

    /* RV22-ENG-07：NaN/Inf 输入与预污染状态都不得永久污染。 */
    auto nan_h = std::make_unique<auradsp_handle_s>();
    nan_h->sample_rate = 48000.0f;
    nan_h->p.deesser_enable.store(1, std::memory_order_relaxed);
    nan_h->p.deesser_freq.store(6000.0f, std::memory_order_relaxed);
    nan_h->p.deesser_amount.store(1.0f, std::memory_order_relaxed);
    float poison[4] = {NAN, INFINITY, -INFINITY, NAN};
    deesser_process(nan_h.get(), poison, 2);
    Check(std::isfinite(poison[0]) && std::isfinite(poison[1]) &&
              std::isfinite(poison[2]) && std::isfinite(poison[3]),
          "RV22-ENG-07: stereo deesser must emit finite samples for NaN/Inf input");
    Check(std::isfinite(nan_h->deesser_lp[0]) &&
              std::isfinite(nan_h->deesser_lp[1]) &&
              std::isfinite(nan_h->deesser_env[0]),
          "RV22-ENG-07: stereo deesser state must stay finite after NaN/Inf input");
    nan_h->deesser_lp[0] = NAN;
    nan_h->deesser_lp[1] = INFINITY;
    nan_h->deesser_env[0] = NAN;
    fill_alt(buf);
    deesser_process(nan_h.get(), buf.data(), kFrames);
    bool all_finite = true, recovered_attenuation = false;
    for (int i = 0; i < kFrames; ++i) {
        if (!std::isfinite(buf[i * 2]) || !std::isfinite(buf[i * 2 + 1]))
            all_finite = false;
        if (std::fabs(buf[i * 2]) < 0.9f) recovered_attenuation = true;
    }
    Check(all_finite && recovered_attenuation,
          "RV22-ENG-07: stereo deesser must recover from poisoned state");

    auto nan_mc = std::make_unique<auradsp_handle_s>();
    nan_mc->sample_rate = 48000.0f;
    nan_mc->p.deesser_enable.store(1, std::memory_order_relaxed);
    nan_mc->p.deesser_freq.store(6000.0f, std::memory_order_relaxed);
    nan_mc->p.deesser_amount.store(1.0f, std::memory_order_relaxed);
    nan_mc->deesser_lp[0] = NAN;
    nan_mc->deesser_env[0] = NAN;
    float mc_poison[4] = {NAN, 0.5f, INFINITY, -0.5f};
    deesser_process_mc(nan_mc.get(), mc_poison, 2, 2);
    Check(std::isfinite(mc_poison[0]) && std::isfinite(mc_poison[2]) &&
              std::isfinite(nan_mc->deesser_lp[0]) &&
              std::isfinite(nan_mc->deesser_env[0]),
          "RV22-ENG-07: MC deesser must recover from NaN input/state");
    return failures;
}

int RunHarmonicBoundary() {
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->p.exciter_amount.store(0.01f, std::memory_order_relaxed);
    h->p.exciter_oversample.store(1, std::memory_order_relaxed);
    h->p.exciter_hifreq.store(3000.0f, std::memory_order_relaxed);
    float impulse[2] = {1.0f, 0.0f};
    exciter_process(h.get(), impulse, 1);
    Check(std::fabs(impulse[0]) < 1e-6f,
          "exciter dry path must retain the 21-sample oversampler latency");
    float silence[2] = {};
    for (int i = 0; i < 21; ++i) exciter_process(h.get(), silence, 1);
    Check(silence[0] > 0.99f, "exciter dry impulse must emerge after 21 samples");

    h->p.exciter_amount.store(0.0f, std::memory_order_relaxed);
    float zeroOutput[2] = {0.25f, -0.5f};
    exciter_process(h.get(), zeroOutput, 1);
    Check(zeroOutput[0] == 0.25f && zeroOutput[1] == -0.5f,
          "zero exciter must be bit exact");
    Check(h->exc_os[0].up_pos == 0 && h->exc_os[0].down_pos == 0,
          "zero exciter must reset and not advance its oversampler");

    h->p.exciter_amount.store(0.01f, std::memory_order_relaxed);
    h->p.exciter_channels.store(0x03, std::memory_order_relaxed);
    float mcImpulse[2] = {1.0f, 0.0f};
    exciter_process_mc(h.get(), mcImpulse, 1, 2);
    Check(std::fabs(mcImpulse[0]) < 1e-6f,
          "MC exciter dry path must retain the 21-sample oversampler latency");
    float mcSilence[2] = {};
    for (int i = 0; i < 21; ++i) exciter_process_mc(h.get(), mcSilence, 1, 2);
    Check(mcSilence[0] > 0.99f, "MC exciter dry impulse must emerge after 21 samples");

    auto p = std::make_unique<auradsp_handle_s>();
    p->sample_rate = 48000.0f;
    p->p.bass_harmonics.store(1.0f, std::memory_order_relaxed);
    p->p.bass_harmonicblend.store(1.0f, std::memory_order_relaxed);
    p->p.bass_oversample.store(1, std::memory_order_relaxed);
    p->p.bass_subfreq.store(10.0f, std::memory_order_relaxed);
    p->p.bass_cutoff_f.store(120.0f, std::memory_order_relaxed);
    float psychoImpulse[2] = {1.0f, 0.0f};
    basspsycho_process(p.get(), psychoImpulse, 1);
    Check(std::fabs(psychoImpulse[0]) < 1e-6f,
          "basspsycho dry path must retain the 21-sample oversampler latency");
    float psychoSilence[2] = {};
    for (int i = 0; i < 21; ++i) basspsycho_process(p.get(), psychoSilence, 1);
    Check(psychoSilence[0] > 0.99f, "basspsycho dry impulse must emerge after 21 samples");
    p->p.bass_harmonics.store(0.0f, std::memory_order_relaxed);
    float psychoZero[2] = {0.25f, -0.5f};
    basspsycho_process(p.get(), psychoZero, 1);
    Check(psychoZero[0] == 0.25f && psychoZero[1] == -0.5f,
          "zero basspsycho must be bit exact");
    Check(p->psycho_os[0].up_pos == 0 && p->psycho_os[0].down_pos == 0,
          "zero basspsycho must reset and not advance its oversampler");
    return failures;
}

int RunLoudnessBoundary() {
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->p.loudness_amount.store(1.0f, std::memory_order_relaxed);
    float stereo[128 * 2];
    for (int i = 0; i < 128 * 2; ++i) stereo[i] = 0.1f;
    loudness_process(h.get(), stereo, 128);
    const double expected = 0.1 * (1.0 - std::exp(-128.0 / (0.5 * 48000.0)));
    Check(std::fabs(h->loud_level - expected) < 1e-6,
          "loudness envelope must use a frame-based 0.5s time constant");

    h->p.loudness_amount.store(0.0f, std::memory_order_relaxed);
    h->loud_lp[0] = h->loud_lp[1] = 0.25f;
    h->loud_hp[0] = h->loud_hp[1] = -0.125f;
    h->loud_level = 0.2;
    loudness_process(h.get(), stereo, 128);
    Check(h->loud_level == 0.0 && h->loud_lp[0] == 0.0 && h->loud_hp[0] == 0.0,
          "zero loudness must reset rather than freeze IIR state");

    auto mc = std::make_unique<auradsp_handle_s>();
    mc->sample_rate = 48000.0f;
    mc->p.loudness_amount.store(1.0f, std::memory_order_relaxed);
    mc->p.loudness_channels.store(0xC0, std::memory_order_relaxed);
    float mcIo[8] = {};
    mcIo[0] = mcIo[1] = 0.5f;
    mcIo[6] = mcIo[7] = 0.01f;
    loudness_process_mc(mc.get(), mcIo, 1, 8);
    const double mcExpected = 0.01 * (1.0 - std::exp(-1.0 / (0.5 * 48000.0)));
    Check(std::fabs(mc->loud_level - mcExpected) < 1e-6,
          "MC loudness RMS must include only selected channels");
    return failures;
}

int RunTubeDcBoundary() {
    VacuumTube tube = {};
    VTInit(&tube, 48000.0);
    tube.character = 0;
    tube.drywet = 1.0f;
    tube.outcomp = 0.0f;
    tube.pregain = 4.0f;
    tube.postgain = 0.25f;
    float left[9600], right[9600], outLeft[9600], outRight[9600];
    for (int i = 0; i < 9600; ++i) {
        left[i] = right[i] = (i / 240) % 2 == 0 ? 1.0f : -1.0f;
    }
    VTProcess(&tube, left, right, outLeft, outRight, 9600);
    double mean = 0.0;
    double energy = 0.0;
    for (int i = 4800; i < 9600; ++i) {
        mean += outLeft[i];
        energy += outLeft[i] * outLeft[i];
    }
    mean /= 4800.0;
    Check(std::fabs(mean) < 0.01, "Tube squared-harmonic branch must reject DC");
    Check(std::sqrt(energy / 4800.0) > 0.02, "Tube DC blocker must preserve harmonics");
    return failures;
}

int RunVizFftBoundary() {
    /* ENG-05: viz.fftSize=8192 is a legal value, but compute_bands
     * capped nmag at 2048 bins (fs/4 at 48k), so every band above
     * 12 kHz read exactly zero. A 16 kHz tone must light band 30. */
    auradsp_handle h = auradsp_create(48000.0f, 512);
    Check(h != nullptr, "create viz fft engine");
    if (!h) return failures;
    int32_t fft_size = 8192;
    Check(auradsp_set_param(h, "viz.fftSize", &fft_size, 4) == AURADSP_OK,
          "viz.fftSize=8192 accepted before first frame");
    float in[512 * 2];
    float out[512 * 2];
    const double pi = std::acos(-1.0);
    for (int block = 0; block < 40; ++block) {
        for (int i = 0; i < 512; ++i) {
            const float s = (float)(0.5 * std::sin(
                2.0 * pi * 16000.0 * (block * 512 + i) / 48000.0));
            in[i * 2] = s;
            in[i * 2 + 1] = s;
        }
        auradsp_process(h, in, out, 512);
    }
    auradsp_viz_frame frames[64];
    const uint32_t got = auradsp_viz_read(h, frames, 64);
    Check(got > 0, "viz frames produced at fftSize=8192");
    if (got > 0) {
        const auradsp_viz_frame& f = frames[got - 1];
        float top = 0.0f;
        for (int b = 29; b < AURADSP_VIZ_BANDS; ++b)
            top = (std::max)(top, f.eq_in_spectrum[b]);
        Check(top > 0.1f,
              "16kHz tone must appear in top bands at fftSize=8192");
    }
    auradsp_destroy(h);

    /* W-08: 48k/4096 下 band0 [20,25) 含 bin2，band1 [25,31) 无 bin 中心；
     * 旧口径把 band1 也落到 bin2，两根柱恒等高。窄带改按几何中心插值。 */
    const float binHz = 48000.0f / 4096.0f;
    const float magFixture[8] = {0.0f, 0.0f, 1.0f, 0.5f, 0.0f, 0.0f, 0.0f, 0.0f};
    int bins0 = -1, bins1 = -1;
    const float m0 = BandPeakMagnitude(magFixture, 20.0f, 25.0f, binHz, 8, &bins0);
    const float m1 = BandPeakMagnitude(magFixture, 25.0f, 31.0f, binHz, 8, &bins1);
    Check(bins0 == 1 && bins1 == 0,
          "48k/4096 band0 uses bin2 and band1 interpolates without a bin");
    Check(m0 > 0.99f && m1 > 0.80f && m1 < 0.83f,
          "narrow band interpolation yields a distinct band1 magnitude");
    return failures;
}


int RunAudioFileBoundary() {
    /* ENG-04: MP3 decode must stay bounded (frame cap enforced during
     * streaming decode) while ordinary files still decode to stereo.
     * Fixture: 0.1 s 440 Hz mono sine, 8 kHz, generated with ffmpeg
     * (-write_xing 0 -id3v2_version 0), embedded verbatim. */
    static const unsigned char kMp3[] = {
255,227,24,196,0,13,8,6,226,89,65,0,2,146,52,37,224,127,192,24,
62,15,131,225,240,64,16,4,1,12,31,231,193,243,232,28,8,6,50,239,
212,8,28,156,255,255,19,130,26,129,48,254,39,4,29,80,12,63,147,4,
56,12,255,12,116,170,129,129,134,24,0,1,255,227,24,196,6,14,128,246,
172,241,148,40,0,145,120,154,49,255,46,147,38,68,215,248,203,19,32,20,
208,49,52,208,0,173,13,9,76,13,33,209,222,17,2,135,76,99,127,248,
136,116,58,96,240,120,167,127,149,17,5,65,81,17,239,252,21,229,123,124,
148,203,102,165,255,227,24,196,7,14,121,10,160,1,153,64,0,63,255,244,
246,247,27,150,199,159,88,175,255,252,251,254,112,244,193,23,208,128,51,32,
144,112,58,255,246,14,12,132,160,18,19,131,162,214,79,255,194,84,39,163,
89,44,85,159,243,165,103,87,76,65,77,69,51,46,49,48,255,227,24,196,
8,0,0,3,72,1,192,0,0,48,85,85,85,85,85,85,85,85,85,85,
85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,
85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,85,
85,85,85,85,85,85,85,85,    };
#if defined(_WIN32)
    const long pid = (long)_getpid();
#else
    const long pid = (long)getpid();
#endif
    const std::string path =
        "decode_fixture_" + std::to_string(pid) + ".mp3";
    {
        std::ofstream f(path, std::ios::binary);
        f.write((const char*)kMp3, sizeof(kMp3));
    }
    int rate = 0;
    uint64_t frames = 0;
    float* pcm = auradsp_decode_audio_file(path.c_str(), &rate, &frames);
    Check(pcm != nullptr, "embedded MP3 fixture decodes");
    Check(rate == 8000, "MP3 sample rate reported");
    Check(frames > 400 && frames < 4000, "MP3 frame count sane");
    if (pcm) {
        bool finite = true;
        for (uint64_t i = 0; i < frames * 2; ++i)
            finite = finite && std::isfinite(pcm[i]) &&
                     pcm[i] >= -1.0f && pcm[i] <= 1.0f;
        Check(finite, "MP3 output stereo, finite, clamped");
        /* Mono source must be duplicated into both channels. */
        bool duplicated = true;
        for (uint64_t i = 0; i < frames; ++i)
            duplicated = duplicated && pcm[i * 2] == pcm[i * 2 + 1];
        Check(duplicated, "mono MP3 duplicated to stereo");
        auradsp_free_audio_buffer(pcm);
    }
    std::remove(path.c_str());
    /* Garbage input is rejected, not decoded unbounded. */
    const std::string bad_path =
        "decode_garbage_" + std::to_string(pid) + ".mp3";
    {
        std::ofstream f(bad_path, std::ios::binary);
        for (int i = 0; i < 4096; ++i) f.put((char)(i * 37 + 11));
    }
    rate = 0;
    frames = 0;
    float* bad = auradsp_decode_audio_file(bad_path.c_str(), &rate, &frames);
    Check(bad == nullptr, "garbage MP3 rejected");
    if (bad) auradsp_free_audio_buffer(bad);
    std::remove(bad_path.c_str());

    /* ENG-14: a >2 GiB file must be measured with a 64-bit size. On
     * Windows `long` is 32-bit, so ftell overflowed negative and the
     * IR loader reported "file too small" for a huge file (and the
     * gate.maxFileMb ceiling of 4096 was unreachable). Sparse file:
     * no real disk blocks. With a 1 MiB gate the correct verdict is
     * "too large", never "too small". */
    const std::string big_path =
        "decode_big_" + std::to_string(pid) + ".wav";
    {
        std::ofstream f(big_path, std::ios::binary);
        f.seekp((std::streamoff)2684354560LL); /* 2.5 GiB */
        f.put(0);
    }
    auradsp_handle h = auradsp_create(48000.0f, 512);
    Check(h != nullptr, "create big-file engine");
    if (h) {
        float gate_mb = 1.0f;
        auradsp_set_param(h, "gate.maxFileMb", &gate_mb, 4);
        const auradsp_status st = auradsp_set_param(
            h, "convolver.ir.path", big_path.c_str(),
            (uint32_t)big_path.size());
        Check(st == AURADSP_E_PARAM, "oversized IR rejected");
        const char* err = auradsp_last_error(h);
        Check(err && std::strstr(err, "too large") != nullptr,
              ">2GiB IR must report too large, not too small");
        auradsp_destroy(h);
    }
    std::remove(big_path.c_str());
    return failures;
}

int RunChannelGuardBoundary() {
    /* ENG-16: internal MC entry points must not shift by an unclamped
     * channel count ((1u << ch) is UB for ch >= 32) nor clamp the row
     * stride. Callers guarantee ch in {2,4,6,8} today; this pins the
     * defense so widening the contract cannot silently UB. Run under
     * UBSan this aborted before the fix. */
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->p.filter_channels.store(0xFF, std::memory_order_relaxed);
    h->p.shelf_channels.store(0xFF, std::memory_order_relaxed);
    h->p.tube_channels.store(0xFF, std::memory_order_relaxed);
    h->p.tube_enable.store(1, std::memory_order_relaxed);
    constexpr int kCh = 40;
    float io[4 * kCh];
    for (float& v : io) v = 0.25f;
    filter_process_mc(h.get(), io, 4, kCh);
    shelf_process_mc(h.get(), io, 4, kCh);
    tube_process_mc(h.get(), io, 4, kCh);
    bool tail_untouched = true;
    for (int i = 0; i < 4; ++i)
        for (int c = 8; c < kCh; ++c)
            tail_untouched = tail_untouched && io[i * kCh + c] == 0.25f;
    Check(tail_untouched,
          "channels beyond the mask width must be left untouched");
    return failures;
}

int RunLatencyRateBoundary() {
    /* ENG-11: discrete + binaural fold consumes comp in the stereo
     * chain at the work rate (jdsp.fs), so compute_latency must not
     * price comp frames at the device rate. At 96k device / 48k work
     * the folded figure is ~2x the discrete-MC figure. */
    auto make = [](bool binaural) {
        auto h = std::make_unique<auradsp_handle_s>();
        h->sample_rate = 96000.0f;
        h->jdsp.fs = 48000.0f;
        h->pending_mode.store(1, std::memory_order_relaxed);
        h->pending_channels.store(6, std::memory_order_relaxed);
        h->p.comp_enable.store(1, std::memory_order_relaxed);
        h->p.spatial_enable.store(1, std::memory_order_relaxed);
        h->p.spatial_binaural.store(binaural ? 1 : 0,
                                    std::memory_order_relaxed);
        h->max_block = 512;
        double ms = 0.0;
        compute_latency(h.get(), &ms);
        return ms;
    };
    const double discrete = make(false);
    const double folded = make(true);
    /* Spatial nominal 1 ms is common to both; comp dominates. */
    Check(folded > discrete * 1.5,
          "binaural fold must price comp latency at the work rate");
    return failures;
}

int RunProbeBoundary() {
    /* ENG-15: fractional sample rates (device clocks rarely report
     * exact integers through every stack) must round into the create
     * domain instead of failing with -2; rates above the engine's
     * 192 kHz ceiling are an explicit -2, not a silent clamp to a
     * rate the measurement would then misreport. */
    uint32_t samples = 0;
    const int rc = auradsp_probe_component_current(
        "haas", 12.0, 44100.5, &samples);
    Check(rc == 0, "fractional sample rate probe must succeed");
    Check(samples > 400 && samples < 700,
          "haas 12ms at 44.1k measures ~529 samples");
    uint32_t again = 0;
    const int rc2 = auradsp_probe_component_current(
        "haas", 12.0, 44100.5, &again);
    Check(rc2 == 0 && again == samples,
          "probe result repeatable (no cross-pass state residue)");
    uint32_t dummy = 0;
    Check(auradsp_probe_component_current("haas", 12.0, 384000.0,
                                          &dummy) == -2,
          "above-ceiling sample rate is an explicit -2");
    return failures;
}

int RunEelRamBoundary() {
    /* PLT-08: POSIX clear used to memset the full 64 MB, physically
     * committing every page and defeating the lazy-commit design.
     * After touching one page and clearing, resident growth must stay
     * far below 64 MB, and cleared memory must read back as zero. */
    float* ram = (float*)aura_eel_ram_alloc();
    Check(ram != nullptr, "eel ram alloc");
    if (!ram) return failures;
    ram[0] = 1.0f;
    ram[1000] = 2.0f;
#if defined(__linux__)
    auto resident_kb = []() -> long {
        std::ifstream f("/proc/self/statm");
        long total = 0, resident = 0;
        if (f >> total >> resident) return resident * 4; /* 4K pages */
        return -1;
    };
    const long before = resident_kb();
    aura_eel_ram_clear(ram);
    const long after = resident_kb();
    if (before >= 0 && after >= 0)
        Check(after - before < 16 * 1024,
              "eel ram clear must not commit the full 64MB");
#else
    aura_eel_ram_clear(ram);
#endif
    Check(ram[0] == 0.0f && ram[1000] == 0.0f,
          "eel ram clear zeroes touched pages");
    ram[0] = 3.0f;
    Check(ram[0] == 3.0f, "eel ram writable after clear");
    aura_eel_ram_free(ram);
    return failures;
}

int RunLiveProgSliderBoundary() {
    /* ENG-09: slider values publish through atomics + generation and
     * are written into VM registers on the RT thread at block start.
     * Behavior pin: gain follows slider1 across param changes. */
    auradsp_handle h = auradsp_create(48000.0f, 512);
    Check(h != nullptr, "create slider engine");
    if (!h) return failures;
    const char* code =
        "@init\n@slider\n@sample\nspl0 *= slider1; spl1 *= slider1;\n";
    Check(auradsp_set_param(h, "liveprog.code", code,
                            (uint32_t)std::strlen(code)) == AURADSP_OK,
          "load slider script");
    int32_t one = 1;
    auradsp_set_param(h, "liveprog.enable", &one, 4);
    auto run_peak = [&](float slider) {
        auradsp_set_param(h, "liveprog.param1", &slider, 4);
        float in[512 * 2], out[512 * 2];
        for (int i = 0; i < 512 * 2; ++i) in[i] = 0.25f;
        float peak = 0.0f;
        for (int b = 0; b < 8; ++b) {
            auradsp_process(h, in, out, 512);
            for (float v : out) peak = (std::max)(peak, std::fabs(v));
        }
        return peak;
    };
    const float half = run_peak(0.5f);
    const float quarter = run_peak(0.25f);
    Check(half > 0.01f, "slider1=0.5 produces output");
    Check(quarter > 0.001f && quarter < half * 0.75f,
          "slider1 change reaches the VM on a following block");
    auradsp_destroy(h);
    return failures;
}

int RunSpatialBoundary() {
    const float front = spatial_itd_samples(179.999f, 48000.0f);
    const float rear = spatial_itd_samples(-179.999f, 48000.0f);
    Check(std::fabs(front - rear) < 0.05f,
          "ITD must remain continuous across the +/-180 degree wrap");
    /* ENG-02: far-ear cutoff must use degree units end to end. At 30
     * degrees it is still ~7182 Hz; the old radian denominator saturated
     * it at 2500 Hz for anything beyond ~1.92 degrees.
     * 2026-12-31 标定：fc@110° 2500→5000 Hz（kSpatFarLpMinHz）。 */
    Check(std::fabs(spatial_far_ear_fc(0.0f) - 8000.0f) < 1.0f &&
          std::fabs(spatial_far_ear_fc(30.0f) - 7181.82f) < 1.0f &&
          std::fabs(spatial_far_ear_fc(-30.0f) - 7181.82f) < 1.0f &&
          std::fabs(spatial_far_ear_fc(110.0f) - 5000.0f) < 1.0f &&
          std::fabs(spatial_far_ear_fc(150.0f) - 5000.0f) < 1.0f,
          "far-ear lowpass cutoff must reach the calibrated floor only at 110 degrees");
    Check(spatial_itd_samples(180.0f, 48000.0f) < 0.05f &&
          std::fabs(spatial_itd_samples(120.0f, 48000.0f) -
                    spatial_itd_samples(60.0f, 48000.0f)) < 0.01f,
          "rear-hemisphere ITD must fold around 90 degrees");
    /* 2026-12-31 标定：远耳增益 90° 处 10 dB（0.31623），立体声与多声道双耳共用。 */
    Check(std::fabs(spatial_far_gain(0.0f) - 1.0f) < 1e-6f &&
          std::fabs(spatial_far_gain(90.0f) - 0.31623f) < 1e-4f &&
          std::fabs(spatial_far_gain(-90.0f) - 0.31623f) < 1e-4f &&
          std::fabs(spatial_far_gain(180.0f) - 0.31623f) < 1e-4f &&
          std::fabs(spatial_far_gain(45.0f) - 0.65811f) < 1e-4f,
          "far-ear gain must follow calibrated 10 dB slope at 90 degrees");

    float previousFc = 0.0f, previousDb = 0.0f;
    float maxPinnaJump = 0.0f, maxPinnaFcJump = 0.0f;
    for (int i = 0; i <= 40; ++i) {
        float fc = 0.0f, db = 0.0f;
        spatial_pinna_peak(80.0f + i * 0.5f, 0.0f, &fc, &db);
        if (i > 0) {
            maxPinnaJump = (std::max)(maxPinnaJump, std::fabs(db - previousDb));
            maxPinnaFcJump = (std::max)(maxPinnaFcJump, std::fabs(fc - previousFc));
        }
        previousFc = fc;
        previousDb = db;
    }
    Check(maxPinnaJump < 1.5f && maxPinnaFcJump < 200.0f,
          "pinna gain and frequency must interpolate across 90 degrees");

    /* [B3-R2] 远耳权重只落在远耳上：中置两耳都是近耳，峰增益必须回到 +2.2dB。
     * 2026-12-31 标定：后向耳廓衰减 6.2→0dB，90° 近耳 +2.2dB、远耳再扣 1dB 到 +1.2dB
     * （旧值为 -0.9/-1.9dB）。 */
    float pinnaFc = 0.0f, pinnaDb = 0.0f;
    spatial_pinna_peak(0.0f, 0.0f, &pinnaFc, &pinnaDb);
    Check(std::fabs(pinnaDb - 2.2f) < 1e-4f,
          "centre pinna peak must stay at +2.2dB for both ears");
    spatial_pinna_peak(90.0f, 0.0f, &pinnaFc, &pinnaDb);
    Check(std::fabs(pinnaDb - 2.2f) < 0.05f,
          "90deg near-ear pinna peak must be +2.2dB after calibration");
    spatial_pinna_peak(90.0f, 1.0f, &pinnaFc, &pinnaDb);
    Check(std::fabs(pinnaDb - 1.2f) < 0.05f,
          "90deg far-ear pinna peak must be +1.2dB after calibration");

    SpatialImageTap taps[12] = {};
    const int count = spat_image_taps(48000.0f, 1.0f, 0.0f, taps, 12);
    const float hx = 2.5f, hy = 3.5f, ey = 1.5f;
    float expected[12];
    int n = 0;
    expected[n++] = std::hypot(2 * hx, ey);
    expected[n++] = std::hypot(-2 * hx, ey);
    expected[n++] = std::hypot(0.0f, 2 * hy - ey);
    expected[n++] = std::hypot(0.0f, -2 * hy - ey);
    expected[n++] = std::hypot(4 * hx, ey);
    expected[n++] = std::hypot(-4 * hx, ey);
    expected[n++] = std::hypot(0.0f, 4 * hy + ey);
    expected[n++] = std::hypot(0.0f, ey - 4 * hy);
    for (int sx : {-1, 1})
        for (int sy : {-1, 1})
            expected[n++] = std::hypot(sx * 2 * hx, sy * 4 * hy + ey);
    std::sort(expected, expected + n);
    int actual[12];
    for (int i = 0; i < count; ++i) actual[i] = taps[i].off;
    std::sort(actual, actual + count);
    bool geometryOk = count == n;
    for (int i = 0; geometryOk && i < count; ++i) {
        const int oracle = (int)(expected[i] / 343.0f * 48000.0f + 0.5f);
        geometryOk = std::fabs((float)(actual[i] - oracle)) <= 1.0f;
    }
    Check(geometryOk, "second-order image taps must match shoebox oracle");

    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->p.spatial_room.store(0.0f, std::memory_order_relaxed);
    h->p.spatial_width.store(1.0f, std::memory_order_relaxed);
    h->p.spatial_center.store(1.0f, std::memory_order_relaxed);
    h->p.spatial_mix.store(1.0f, std::memory_order_relaxed);
    h->p.spatial_headazim.store(0.0f, std::memory_order_relaxed);
    float io[16 * 2];
    for (int i = 0; i < 16 * 2; ++i) io[i] = 0.1f;
    spatial_process(h.get(), io, 16);
    Check(h->spat_lp[1] > 0.0f, "center dead zone must advance far-ear lowpass state");

    Check(layout_for(7).bc == 6, "6.1 layout must map ch6 to back-center");
    {
        auradsp_handle lh = auradsp_create(48000.0f, 512);
        Check(lh != nullptr, "create layout rejection engine");
        if (lh) {
            int eight = 8, one = 1, zero = 0;
            Check(auradsp_set_param(lh, "channels.count", &eight, 4) == AURADSP_OK &&
                      auradsp_set_param(lh, "channels.mode", &one, 4) == AURADSP_OK,
                  "layout: 8ch discrete setup");
            Check(auradsp_set_param(lh, "channels.layout", &one, 4) != AURADSP_OK,
                  "channels.layout=1 must be rejected (5.1.2 removed)");
            Check(auradsp_set_param(lh, "channels.layout", &zero, 4) == AURADSP_OK,
                  "channels.layout=0 must remain accepted");
            auradsp_destroy(lh);
        }
    }
    {
        auradsp_handle lh = auradsp_create(48000.0f, 512);
        Check(lh != nullptr, "create output geometry engine");
        if (lh) {
            int six = 6, two = 2, zero = 0, one = 1;
            Check(auradsp_set_param(lh, "channels.count", &six, 4) == AURADSP_OK,
                  "output geometry: 6ch setup");
            auradsp_geometry g0{};
            Check(auradsp_get_active_geometry(lh, &g0) == AURADSP_OK,
                  "output geometry: initial active snapshot");
            Check(auradsp_set_param(lh, "spatial.output", &two, 4) == AURADSP_OK,
                  "output geometry: spatial.output=2 accepted");
            Check(lh->active_output.load(std::memory_order_relaxed) == 0,
                  "output geometry: active output stays old before block");
            Check(lh->p.spatial_output.load(std::memory_order_relaxed) == 2,
                  "output geometry: pending output visible immediately");
            uint64_t pending = 0;
            Check(auradsp_request_geometry(lh, 6, 0, &pending) == AURADSP_OK &&
                      pending > g0.generation,
                  "output geometry: output change advances pending generation");
            float in[16 * 6] = {};
            float out[16 * 6] = {};
            auradsp_process(lh, in, out, 16);
            auradsp_geometry g1{};
            Check(auradsp_get_active_geometry(lh, &g1) == AURADSP_OK &&
                      g1.generation == pending,
                  "output geometry: block activates output generation");
            Check(lh->active_output.load(std::memory_order_relaxed) == 2,
                  "output geometry: active output switches at block boundary");
            Check(lh->active_layout.load(std::memory_order_relaxed) == 0,
                  "output geometry: active layout remains legacy");
            Check(auradsp_set_param(lh, "channels.layout", &one, 4) == AURADSP_E_PARAM,
                  "output geometry: layout=1 rejected");
            Check(auradsp_set_param(lh, "channels.layout", &zero, 4) == AURADSP_OK,
                  "output geometry: layout=0 accepted");
            auradsp_destroy(lh);
        }
    }
    auto binaural_band_ratio = [](int channel, float frequency) {
        auto renderer = std::make_unique<auradsp_handle_s>();
        renderer->sample_rate = 48000.0f;
        renderer->p.spatial_room.store(0.0f, std::memory_order_relaxed);
        renderer->p.spatial_width.store(1.0f, std::memory_order_relaxed);
        renderer->p.spatial_center.store(1.0f, std::memory_order_relaxed);
        renderer->p.spatial_mix.store(1.0f, std::memory_order_relaxed);
        renderer->p.spatial_headazim.store(0.0f, std::memory_order_relaxed);
        float input[512 * 7] = {};
        float stereo[512 * 2] = {};
        const double pi = std::acos(-1.0);
        for (int i = 0; i < 512; ++i)
            input[i * 7 + channel] = (float)(0.1 * std::sin(2.0 * pi * frequency * i / 48000.0));
        spatial_binaural_process(renderer.get(), input, stereo, 512, 7);
        double energy = 0.0;
        for (int i = 256; i < 512; ++i)
            energy += (double)stereo[i * 2] * stereo[i * 2] +
                      (double)stereo[i * 2 + 1] * stereo[i * 2 + 1];
        return std::sqrt(energy / (2.0 * 256.0));
    };
    const float rearRatio = binaural_band_ratio(6, 10000.0f) /
                            (float)binaural_band_ratio(6, 440.0f);
    const float frontRatio = binaural_band_ratio(2, 10000.0f) /
                             (float)binaural_band_ratio(2, 440.0f);
    /* 2026-12-31 标定把后向耳廓衰减降到 0 dB、远耳增益升到 10 dB（双耳路径同步），
     * 实测 rear/front = 0.913：后向 10k/440 仍低于前方（后向更暗），但差距较旧参数收窄；
     * 阈值由 0.8 调整为 0.95。 */
    Check(rearRatio < frontRatio * 0.95f,
          "6.1 back-center must use rear pinna geometry");
    return failures;
}

int RunReverbStateBoundary() {
    auto low = std::make_unique<sf_reverb_state_st>();
    auto high = std::make_unique<sf_reverb_state_st>();
    sf_presetreverb(low.get(), 44100, SF_REVERB_PRESET_PLATEHIGH);
    sf_presetreverb(high.get(), 48000, SF_REVERB_PRESET_PLATEHIGH);
    const double lowDelay = (double)low->outco[7] / 44100.0;
    const double highDelay = (double)high->outco[7] / 48000.0;
    Check(std::fabs(lowDelay - highDelay) / highDelay < 0.01,
          "vendor reverb tuning must preserve physical delay across rates");

    for (int preset = SF_REVERB_PRESET_PLATEHIGH;
         preset <= SF_REVERB_PRESET_LONGREVERB2; ++preset) {
        auto rv = std::make_unique<sf_reverb_state_st>();
        sf_presetreverb(rv.get(), 192000, (sf_reverb_preset)preset);
        Check(rv->earlyref.delayPWL.size == rv->earlyref.delaytblL[17] + 10 &&
              rv->earlyref.delayPWR.size == rv->earlyref.delaytblR[17] + 10,
              "192k early reflections must not clamp their shared delay");
        Check(rv->combL.size > 8000 && rv->cdelayL.size > 17000 &&
              rv->cbassd1R.size > 16000 && rv->cbassd2R.size > 5600,
              "192k osf2 comb and cross delays must not clamp");
        Check(rv->diffL[0].size > 7000 && rv->cbassap1L.size1 > 21000 &&
              rv->cbassap1R.size1 > 22000 && rv->cbassap2L.size1 > 13000 &&
              rv->cbassap2R.size1 > 16000 && rv->cbassap2L.size2 > 9000 &&
              rv->cbassap2L.size3 > 14000 && rv->cbassap2R.size3 > 15000,
              "192k osf2 allpass capacities must cover tuned delays");
        double tail_energy = 0.0;
        bool finite = true;
        for (int i = 0; i < 4000; ++i) {
            const float input = (i == 0) ? 0.5f : 0.0f;
            float outL = 0.0f, outR = 0.0f;
            sf_reverb_process(rv.get(), input, input, &outL, &outR);
            finite = finite && std::isfinite(outL) && std::isfinite(outR);
            if (i >= 100) tail_energy += (double)outL * outL + (double)outR * outR;
        }
        Check(finite && tail_energy > 1e-8,
              "192k osf2 presets must produce a finite non-empty tail");
    }

    auto custom = std::make_unique<sf_reverb_state_st>();
    sf_advancereverb(custom.get(), 192000, 2, 0.0f, -30.0f, -12.0f, 2.5f,
                     1.0f, 1.0f, 1.0f, 0.25f, 0.15f, 0.7f, 18000.0f,
                     1000.0f, 16000.0f, 18000.0f, 1.8f, 0.1f);
    Check(custom->earlyref.delayPWL.size == custom->earlyref.delaytblL[17] + 10,
          "custom early reflections must retain the 2.5x room capacity");
    Check(custom->lastdelayL.size >= 38000,
          "100ms predelay at 192k/osf2 must retain full capacity");
    Check(sizeof(sf_reverb_state_st) < 8u * 1024u * 1024u,
          "vendor reverb state must stay below the 8MiB gate");

    auto measure_first_wet = [](float delay) {
        auto rv = std::make_unique<sf_reverb_state_st>();
        sf_advancereverb(rv.get(), 48000, 2, 0.0f, -100.0f, -100.0f, 1.0f,
                         1.0f, 1.0f, 0.0f, 0.25f, 0.15f, 0.7f, 18000.0f,
                         1000.0f, 16000.0f, 18000.0f, 1.8f, delay);
        for (int i = 0; i < 12000; ++i) {
            const float input = (i == 0) ? 1.0f : 0.0f;
            float outL = 0.0f, outR = 0.0f;
            sf_reverb_process(rv.get(), input, input, &outL, &outR);
            if (std::fabs(outL) > 1e-4f) return i;
        }
        return -1;
    };
    const int firstWet0 = measure_first_wet(0.0f);
    const int firstWet100 = measure_first_wet(0.1f);
    Check(firstWet0 >= 0 && std::fabs((float)(firstWet100 - firstWet0 - 4800)) <= 2.0f,
          "100ms vendor predelay must remain sample accurate");

    auto configure = [](auradsp_handle_s& handle) {
        handle.sample_rate = 48000.0f;
        handle.p.reverb_preset.store(-2, std::memory_order_relaxed);
        handle.p.fv_decay.store(0.7f, std::memory_order_relaxed);
        handle.p.fv_damp.store(0.5f, std::memory_order_relaxed);
        handle.p.fv_roomsize.store(1.2f, std::memory_order_relaxed);
        handle.p.fv_width.store(1.0f, std::memory_order_relaxed);
        handle.p.fv_wet.store(1.0f, std::memory_order_relaxed);
        handle.p.fv_dry.store(0.0f, std::memory_order_relaxed);
        handle.p.reverb_predelay.store(0.0f, std::memory_order_relaxed);
        handle.p.reverb_lfe.store(0, std::memory_order_relaxed);
        handle.p.reverb_autogain.store(0, std::memory_order_relaxed);
        handle.p.reverb_outgain.store(0.0f, std::memory_order_relaxed);
    };
    auto mc = std::make_unique<auradsp_handle_s>();
    configure(*mc);
    float io[512 * 2] = {};
    for (int block = 0; block < 9; ++block) {
        for (int i = 0; i < 512; ++i) {
            const float s = 0.1f * std::sin(2.0 * 3.14159265358979 * 1000.0 *
                                           (block * 512 + i) / 48000.0);
            io[i * 2] = io[i * 2 + 1] = s;
        }
        if (block == 8) mc->mc_rev.reset_req.store(1, std::memory_order_relaxed);
        mc_reverb_process_mc(mc.get(), io, 512, 2);
    }
    float maxJump = 0.0f;
    for (int i = 241; i < 512; ++i)
        maxJump = (std::max)(maxJump, std::fabs(io[i * 2] - io[(i - 1) * 2]));
    Check(maxJump < 0.02f, "MC reverb reset must not clear delay state mid-block");
    Check(mc->mc_rev.fade == 0.0f && mc->mc_rev.clear_pending &&
          mc->mc_rev.sm_init && mc->mc_rev.len[0] > 2,
          "MC reverb clear must wait for the next block boundary");

    for (int ch : {2, 8}) {
        auto gain = std::make_unique<auradsp_handle_s>();
        configure(*gain);
        gain->p.reverb_outgain.store(6.0f, std::memory_order_relaxed);
        gain->rev_g_sm = 1.0f;
        float silence[128 * 8] = {};
        mc_reverb_process_mc(gain.get(), silence, 128, ch);
        const float alpha = std::exp(-1.0f / (0.002f * 48000.0f));
        const float target = std::pow(10.0f, 6.0f * 0.05f);
        float expected = 1.0f;
        for (int i = 0; i < 128; ++i)
            expected = alpha * expected + (1.0f - alpha) * target;
        Check(std::fabs(gain->rev_g_sm - expected) < 1e-4f,
              "MC reverb gain time constant must not depend on channel count");
    }

    auto mc_tail_rms = [&configure](int block) {
        auto handle = std::make_unique<auradsp_handle_s>();
        configure(*handle);
        std::vector<float> input((size_t)block * 2, 0.0f);
        input[0] = input[1] = 0.5f;
        double energy = 0.0;
        int count = 0;
        const int total_frames = (int)(0.6 * 48000.0);
        for (int offset = 0; offset < total_frames; offset += block) {
            const int frames = (std::min)(block, total_frames - offset);
            mc_reverb_process_mc(handle.get(), input.data(), frames, 2);
            if (offset + frames > (int)(0.5 * 48000.0)) {
                const int begin = (std::max)(0, (int)(0.5 * 48000.0) - offset);
                for (int i = begin; i < frames; ++i) {
                    energy += (double)input[i * 2] * input[i * 2] +
                              (double)input[i * 2 + 1] * input[i * 2 + 1];
                    count += 2;
                }
            }
            std::fill(input.begin(), input.end(), 0.0f);
        }
        return std::sqrt(energy / count);
    };
    const double tail128 = mc_tail_rms(128);
    const double tail512 = mc_tail_rms(512);
    const double tail2048 = mc_tail_rms(2048);
    Check(std::fabs(tail128 - tail512) / (std::max)(tail128, tail512) < 0.05 &&
          std::fabs(tail512 - tail2048) / (std::max)(tail512, tail2048) < 0.05,
          "MC reverb decay must be invariant to block size");
    return failures;
}

int RunMultimodalEqBoundary() {
    auto jdsp = std::make_unique<JamesDSPLib>();
    std::memset(jdsp.get(), 0, sizeof(JamesDSPLib));
    jdsp->fs = 48000.0;
    double freq[NUMPTS] = {};
    double gain[NUMPTS] = {};
    for (int i = 0; i < NUMPTS; ++i) {
        freq[i] = 20.0 * std::pow(1000.0, (double)i / (NUMPTS - 1));
        gain[i] = (i == 0) ? -100.0 : ((i == NUMPTS - 1) ? 100.0 : 0.0);
    }
    MultimodalEqualizerAxisInterpolation(jdsp.get(), 0, 1, freq, gain);
    Check(jdsp->mEQ.gain[1] == -64.0, "first multimodal EQ gain must clamp to -64 dB");
    Check(jdsp->mEQ.gain[NUMPTS] == 64.0, "last multimodal EQ gain must clamp to +64 dB");
    Check(jdsp->mEQ.gain[NUMPTS + 1] == 64.0, "Nyquist endpoint must inherit clamped gain");
    return failures;
}

int RunPoolFirstBlock() {
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->max_block = 512;
    JamesDSPGlobalMemoryAllocation();
    Check(JamesDSPInit(&h->jdsp, 512, 48000.0f) == 1,
          "init legacy core for first-block pool reload");
    eq_pool_alloc(h.get());
    arbmag_pool_alloc(h.get());
    h->p.eq_enable.store(1, std::memory_order_relaxed);
    apply_eq(h.get());
    h->jdsp.blockSize = 0;
    h->lat_block_frames.store(0, std::memory_order_relaxed);
    eq_pool_reload(h.get());
    const int eqBank = h->eq_pool.active.load(std::memory_order_acquire);
    Check(h->eq_pool.bank[eqBank].loaded != 0,
          "EQ pool reload must use max_block before first RT block");

    char arb[] = "GraphicEQ: 20 0; 1000 6; 20000 0";
    ArbitraryResponseEqualizerStringParser(&h->jdsp, arb);
    Check(h->jdsp.arbMag.instance.filterLen > 0, "ArbMag fixture must build an IR");
    h->p.arbmag_ready.store(1, std::memory_order_relaxed);
    h->p.arbmag_enable.store(1, std::memory_order_relaxed);
    apply_arbmag(h.get());
    const int arbInitial = h->arbmag_pool.active.load(std::memory_order_acquire);
    Check(h->arbmag_pool.bank[arbInitial].loaded != 0,
          "ArbMag pool fixture must load before blockSize is cleared");
    h->jdsp.blockSize = 0;
    h->lat_block_frames.store(0, std::memory_order_relaxed);
    arbmag_pool_reload(h.get());
    const int arbBank = h->arbmag_pool.active.load(std::memory_order_acquire);
    Check(h->arbmag_pool.bank[arbBank].loaded != 0,
          "ArbMag pool reload must use max_block before first RT block");
    eq_pool_free(h.get());
    arbmag_pool_free(h.get());
    JamesDSPFree(&h->jdsp);
    JamesDSPGlobalMemoryDeallocation();
    return failures;
}

int RunLimiterDequeBoundary() {
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    h->p.limiter_enable.store(1, std::memory_order_relaxed);
    h->p.limiter_lookahead.store(1, std::memory_order_relaxed);
    h->p.limiter_link.store(0, std::memory_order_relaxed);
    h->p.limiter_channels.store(0xFF, std::memory_order_relaxed);
    h->p.limiter_threshold.store(0.0f, std::memory_order_relaxed);
    h->p.limiter_release_ms.store(100.0f, std::memory_order_relaxed);
    float io[16 * 8] = {};
    h->mc_limiter_la_len = 72;
    limiter_process_mc(h.get(), io, 16, 8);
    h->mc_limiter_la_len = 36;
    limiter_process_mc(h.get(), io, 16, 8);
    for (int c = 0; c < 8; ++c)
        Check(h->mc_limiter_dq_len[c] == 36,
              "each limiter channel must reset its deque when lookahead changes");
    return failures;
}

void test_compressor() {
    const std::size_t oldBufEnd =
        offsetof(FFTCompander, oldBuf) +
        sizeof(((FFTCompander*)nullptr)->oldBuf);
    const std::size_t pchAlignment = alignof(ierper);
    const std::size_t alignedPchOffset =
        ((oldBufEnd + pchAlignment - 1) / pchAlignment) * pchAlignment;
    Check(offsetof(FFTCompander, pch) == alignedPchOffset,
          "compressor pch must retain its pre-P-069 offset");
    Check(offsetof(FFTCompander, thresholdDb) > offsetof(FFTCompander, isMono),
          "compressor thresholdDb must follow the pre-existing fields");
    Check(offsetof(FFTCompander, ratio) > offsetof(FFTCompander, isMono),
          "compressor ratio must follow the pre-existing fields");
    Check(offsetof(FFTCompander, kneeDb) > offsetof(FFTCompander, ratio),
          "compressor kneeDb must follow ratio");
    Check(offsetof(FFTCompander, mix) > offsetof(FFTCompander, kneeDb),
          "compressor mix must follow kneeDb");
    Check(offsetof(FFTCompander, attackT) > offsetof(FFTCompander, headRoomdB),
          "compressor attackT must follow headRoomdB");
    Check(offsetof(FFTCompander, releaseT) > offsetof(FFTCompander, attackT),
          "compressor releaseT must follow attackT");
    Check(offsetof(FFTCompander, scHpf) > offsetof(FFTCompander, mix),
          "compressor scHpf must follow mix");

    // FFTCompander is ~1.25MiB; keep fixtures off the default 1MiB Windows stack.
    auto cm = std::make_unique<FFTCompander>();
    cm->thresholdDb = -18.0f;
    cm->ratio = 4.0f;
    cm->kneeDb = 0.0f;
    cm->oldBuf[0] = -18.0f;
    cm->DREmult[0] = -0.35f;
    cm->headRoomdB = 10.0f;

    // P2：7 段上边界映射（FFT bin 频率 = idx * spectralRate）。
    const double bands[7] = {95.0, 200.0, 400.0, 800.0, 1600.0, 3400.0, 7500.0};
    for (int i = 0; i < 7; ++i) cm->freq2[i + 1] = bands[i];
    cm->tfresolution = 1;
    cm->spectralRate = 3200.0f;
    cm->noGridDownsampling = 1; // 测试用线性网格，避免未初始化的 octaveSmooth
    Check(CompressorBandIndex(cm.get(), 0) == 0, "band index at DC is band 0");
    Check(CompressorBandIndex(cm.get(), 1) == 1, "100Hz bin is band 1");
    Check(CompressorBandIndex(cm.get(), 2) == 1, "200Hz bin stays band 1");
    Check(CompressorBandIndex(cm.get(), 3) == 2, "300Hz bin is band 2");
    Check(CompressorBandIndex(cm.get(), 75) == 6, "7500Hz+ is band 6");
    // [L-2 2026-12-22] 回退公式随 spectralRate 线性缩放：187.5/32=5.859 Hz。
    // idx16=93.75Hz 仍 band0，idx17=99.58Hz 已过 95Hz 上界。
    cm->spectralRate = 187.5f;
    Check(CompressorBandIndex(cm.get(), 16) == 0,
          "noGrid 187.5Hz grid: 93.75Hz is band 0");
    Check(CompressorBandIndex(cm.get(), 17) == 1,
          "noGrid 187.5Hz grid: 99.58Hz crosses into band 1");
    cm->spectralRate = 3200.0f;
    // [L-2 2026-12-22] 真实触发点：SetavgBW 在 fcLen==0 时置 noGrid=1。
    cm->procUpTo = 1;
    FFTCompanderSetavgBW(cm.get(), 1.001);
    Check(cm->noGridDownsampling == 1,
          "noGrid reachable when SetavgBW yields fcLen==0");

    // P2：逐段 threshold/ratio + enable/mute/solo 生效。
    cm->mbEnabled = 1;
    cm->bandAnySolo = 0;
    cm->bands[1].thresholdDb = -12.0f;
    cm->bands[1].ratio = 8.0f;
    cm->bands[1].enable = 1;
    cm->bands[1].mute = 0;
    cm->bands[1].solo = 0;
    cm->bands[0].thresholdDb = -30.0f;
    cm->bands[0].ratio = 2.0f;
    cm->bands[0].enable = 1;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 1, -6.0f) - (-5.25f)) < 1e-5f,
          "band 1 must use its own threshold/ratio");
    cm->bands[1].mute = 1;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 1, -6.0f)) < 1e-6f,
          "muted band must bypass");
    cm->bands[1].mute = 0;
    cm->bands[1].enable = 0;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 1, -6.0f)) < 1e-6f,
          "disabled band must bypass");
    cm->bands[1].enable = 1;
    cm->bands[0].solo = 1;
    cm->bandAnySolo = 1;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 1, -6.0f)) < 1e-6f,
          "non-solo band must bypass when any solo is active");
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -6.0f)) > 0.0f,
          "solo band must still compress");
    // 不同段同一检测电平应得到不同 GR：100Hz / 900Hz / 8kHz。
    cm->bandAnySolo = 0;
    cm->bands[0].solo = 0;
    cm->bands[3].thresholdDb = -30.0f;
    cm->bands[3].ratio = 2.0f;
    cm->bands[3].enable = 1;
    cm->bands[6].thresholdDb = -6.0f;
    cm->bands[6].ratio = 20.0f;
    cm->bands[6].enable = 1;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 1, -6.0f) -
                    CompressorDetectorGainDb(cm.get(), 5, -6.0f)) > 0.1f &&
          std::fabs(CompressorDetectorGainDb(cm.get(), 5, -6.0f) -
                    CompressorDetectorGainDb(cm.get(), 80, -6.0f)) > 0.1f,
          "different bands must produce different GR at 100/900/8000Hz");
    cm->mbEnabled = 0;

    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -6.0f) - (-9.0f)) < 1e-5f,
          "gain must use threshold and ratio with uniform -1.0 weight");
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -30.0f)) < 1e-6f,
          "below threshold must be unity");

    cm->ratio = 1.0f;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -6.0f)) < 1e-6f,
          "ratio 1 must be unity");

    cm->ratio = 4.0f;
    cm->DREmult[0] = 0.35f;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -6.0f) - (-9.0f)) < 1e-5f,
          "legacy band coefficient must be ignored (uniform -1.0)");

    // P1a：knee=6 dB 的二次过渡；knee=0 仍逐值走旧硬拐点。
    cm->kneeDb = 6.0f;
    cm->DREmult[0] = -0.35f;
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -24.0f)) < 1e-6f,
          "soft knee below threshold-knee/2 must be unity");
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -21.0f)) < 1e-6f,
          "soft knee lower edge must be unity");
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -18.0f) - (-0.5625f)) < 1e-5f,
          "soft knee at threshold must be half-strength");
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -15.0f) - (-2.25f)) < 1e-5f,
          "soft knee upper edge must match hard slope");
    Check(std::fabs(CompressorDetectorGainDb(cm.get(), 0, -12.0f) - (-4.5f)) < 1e-5f,
          "soft knee above upper edge must match hard slope");

    auto initialized = std::make_unique<FFTCompander>();
    FFTCompanderInit(initialized.get(), 48000.0f, 0, 3, 1.0);
    Check(initialized->oldBuf[0] == -100.0f,
          "compressor detector must start at -100 dB");

    auto identity = std::make_unique<auradsp_handle_s>();
    identity->sample_rate = 48000.0f;
    JamesDSPGlobalMemoryAllocation();
    if (JamesDSPInit(&identity->jdsp, 64, 48000.0f) != 1) {
        Check(false, "init legacy core for compressor band identity");
        JamesDSPGlobalMemoryDeallocation();
        return;
    }
    const double identityFreqs[7] = {95.0, 400.0, 200.0, 800.0, 1600.0, 3400.0, 7500.0};
    const double identityGains[7] = {-0.10, -0.20, -0.30, -0.40, -0.50, -0.60, -0.70};
    const double expectedFreqs[7] = {95.0, 400.0, 401.0, 800.0, 1600.0, 3400.0, 7500.0};
    for (int i = 0; i < 7; ++i) {
        identity->p.comp_freq[i].store((float)identityFreqs[i], std::memory_order_relaxed);
        identity->p.comp_gain[i].store((float)identityGains[i], std::memory_order_relaxed);
    }
    identity->p.comp_enable.store(1, std::memory_order_relaxed);
    identity->p.comp_knee.store(6.0f, std::memory_order_relaxed);
    identity->p.comp_mix.store(0.6f, std::memory_order_relaxed);
    apply_comp(identity.get());
    bool identityPreserved = identity->jdsp.compActive[0][0] != nullptr;
    for (int i = 0; i < 7; ++i) {
        identityPreserved = identityPreserved &&
            identity->jdsp.compActive[0][0]->freq2[i + 1] == expectedFreqs[i] &&
            std::fabs(identity->jdsp.compActive[0][0]->gains2[i + 1] + 1.0) < 1e-6;
    }
    Check(identityPreserved,
          "compressor frequency clamping preserves frequencies and ignores legacy band gains");
    Check(identity->jdsp.compActive[0][0]->kneeDb == 6.0f,
          "compressor commit must publish kneeDb");
    Check(std::fabs(identity->jdsp.compActive[0][0]->mix - 0.6f) < 1e-6f,
          "compressor commit must publish mix");
    identity->p.comp_attack.store(0.001f, std::memory_order_relaxed);
    identity->p.comp_release.store(0.5f, std::memory_order_relaxed);
    apply_comp(identity.get());
    Check(std::fabs(identity->jdsp.compActive[0][0]->attackT - 0.001f) < 1e-6f &&
          std::fabs(identity->jdsp.compActive[0][0]->releaseT - 0.5f) < 1e-6f,
          "compressor commit must publish attack/release times");
    Check(identity->jdsp.compActive[0][0]->attack_fac >
          identity->jdsp.compActive[0][0]->release_fac,
          "shorter attack must produce a larger smoothing coefficient");
    identity->p.comp_sc_hpf.store(120.0f, std::memory_order_relaxed);
    apply_comp(identity.get());
    Check(std::fabs(identity->jdsp.compActive[0][0]->scHpf - 120.0f) < 1e-6f,
          "compressor commit must publish sidechain HPF");
    identity->p.comp_mb_enable.store(1);
    identity->p.comp_band_thr[0].store(-48.0f);
    identity->p.comp_band_ratio[0].store(20.0f);
    identity->p.comp_band_enable[0].store(1);
    apply_comp(identity.get());
    Check(identity->jdsp.compActive[0][0]->mbEnabled == 1 &&
          std::fabs(identity->jdsp.compActive[0][0]->bands[0].thresholdDb + 48.0f) < 1e-6f,
          "compressor commit must publish MB enable and band threshold");
    Check(identity->jdsp.compActive[0][0]->bands[0].enable == 1,
          "MB band must be enabled by default");
    Check(CompressorBandIndex(identity->jdsp.compActive[0][0], 1) == 0,
          "MB detector bin 1 must map to band 0");
    Check(identity->jdsp.compActive[0][0]->bandAnySolo == 0,
          "MB default must have no solo band");
    Check(std::fabs(CompressorDetectorGainDb(identity->jdsp.compActive[0][0], 1, -6.0f)) > 0.0f,
          "MB active band must compress at 100Hz detector");
    JamesDSPFree(&identity->jdsp);
    JamesDSPGlobalMemoryDeallocation();
}

/* [L-9 2026-12-22] 真多声道源判定：FL/FR 之外有活动才转离散。 */
void test_matrix_source_gate() {
    constexpr int frames = 4;
    float buf[6 * frames] = {};
    for (int i = 0; i < frames; ++i) {
        buf[i * 6 + 0] = 0.5f;
        buf[i * 6 + 1] = 0.5f;
    }
    Check(!mx_has_true_multichannel(buf, frames, 6),
          "matrix source gate: FL/FR-only stays matrix");
    for (int i = 0; i < frames; ++i) buf[i * 6 + 4] = 0.5f;  /* SL */
    Check(mx_has_true_multichannel(buf, frames, 6),
          "matrix source gate: SL activity routes discrete");
    Check(!mx_has_true_multichannel(buf, frames, 2),
          "matrix source gate: stereo ch cannot be multichannel");
}

/* [L-9 2026-12-22] 直接驱动矩阵层：覆盖 Phase 0 路由下无法经 engine 到达的
 * 纯 C/SL/FL 输入，验证上混合成系数与 7.1 相关度。
 * [RV22-ENG-04] 源保留分支删除后，C/环绕恒由下混立体声对合成：
 * 纯 SL 的 SL 只得 0.5×（下混 k×SL 入 FL、上混再 ×k），与 FL 的
 * k×SL 合计功率 0.75×，不再双计成 1.5×。
 * [RV27 ENG-08] 上混全部输出（含 FL/FR）再乘固定能量归一
 * n=1/sqrt(2.5)≈0.63245553，L=R 单声道内容总功率从 2.5× 归一到 1×。 */
void test_matrix_coeffs() {
    constexpr int frames = 256;
    constexpr float k = 0.70710678f;
    constexpr float n = 0.63245553f;
    auradsp_handle h = auradsp_create(48000.0f, frames);
    Check(h != nullptr, "matrix coeff: create handle");
    if (!h) return;
    std::vector<float> src((size_t)frames * 8);
    std::vector<float> stereo((size_t)frames * 2);
    std::vector<float> out((size_t)frames * 8);
    auto run = [&](int ch, int fill) {
        h->p.upmix_fill.store(fill, std::memory_order_relaxed);
        for (int c = 0; c < kMxMaxChannels; ++c) h->upmix_hold[c] = 0;
        std::fill(stereo.begin(), stereo.end(), 0.0f);
        std::fill(out.begin(), out.end(), 0.0f);
        const bool ok = mx_downmix(h, src.data(), stereo.data(), frames, ch);
        Check(ok, "matrix coeff: downmix scratch available");
        mx_upmix(h, out.data(), stereo.data(), frames, ch);
    };

    // 纯 C：下混 L=R=k×C，上混合成 C=(L+R)×k×n=0.632×C（固定能量归一），
    // FL/FR 得下混的 k×C×n（合成语义，非源保留）。
    std::fill(src.begin(), src.end(), 0.0f);
    for (int i = 0; i < frames; ++i) src[(size_t)i * 6 + 2] = 0.25f;
    run(6, 0);
    Check(std::fabs(out[2] - 0.25f * n) < 1e-5f,
          "matrix coeff: pure C synthesized at fixed energy norm 0.632x");
    Check(std::fabs(out[0] - 0.25f * k * n) < 1e-5f &&
          std::fabs(out[1] - 0.25f * k * n) < 1e-5f,
          "matrix coeff: pure C downmix reaches FL/FR with norm");

    // 纯 SL：下混 L=k×SL，上混合成 SL=L×k×n=0.5×n×SL；FL 得 k×n×SL，
    // FR/SR 不串扰。功率 FL 0.2×+SL 0.1×=0.3×，无双计。
    std::fill(src.begin(), src.end(), 0.0f);
    for (int i = 0; i < frames; ++i) src[(size_t)i * 6 + 4] = 0.25f;
    run(6, 0);
    Check(std::fabs(out[4] - 0.125f * n) < 1e-5f,
          "matrix coeff: pure SL synthesized at 0.5x*n (no double count)");
    Check(std::fabs(out[0] - 0.25f * k * n) < 1e-5f &&
          std::fabs(out[1]) < 1e-6f && std::fabs(out[5]) < 1e-6f,
          "matrix coeff: pure SL isolated to FL, no right mirror");

    // 纯 FL：仅 FL 输出（乘 n），C/SL 等不凭空出现（默认门控）。
    std::fill(src.begin(), src.end(), 0.0f);
    for (int i = 0; i < frames; ++i) src[(size_t)i * 6] = 0.25f;
    run(6, 0);
    Check(std::fabs(out[0] - 0.25f * n) < 1e-5f &&
          std::fabs(out[1]) < 1e-6f && std::fabs(out[2]) < 1e-6f &&
          std::fabs(out[4]) < 1e-6f && std::fabs(out[5]) < 1e-6f,
          "matrix coeff: pure FL passes with norm without phantom C/surround");

    // 7.1 双环绕有源：下混 L=k×(SL+BL)，第三轮 owner 裁定 SL 与 BL 同取
    // L×kMxCenterCoeff（同侧同信号），SR/BR 同取 R×kMxCenterCoeff。
    std::fill(src.begin(), src.end(), 0.0f);
    for (int i = 0; i < frames; ++i) {
        src[(size_t)i * 8 + 4] = 0.25f;
        src[(size_t)i * 8 + 6] = 0.125f;
    }
    run(8, 0);
    Check(std::fabs(out[4] - 0.1875f * n) < 1e-5f &&
          std::fabs(out[6] - 0.1875f * n) < 1e-5f &&
          std::fabs(out[5]) < 1e-6f && std::fabs(out[7]) < 1e-6f,
          "matrix coeff: 7.1 SL/BL same-side synthesized at 0.5x*n");

    // 立体声源 fill=1：7.1 前/后环绕为不同信号，相关度有界。
    std::fill(src.begin(), src.end(), 0.0f);
    for (int i = 0; i < frames; ++i) {
        const float t = (float)i / 48000.0f;
        src[(size_t)i * 8] = 0.25f * std::sin(2.0f * 3.14159265f * 440.0f * t);
        src[(size_t)i * 8 + 1] =
            0.25f * std::sin(2.0f * 3.14159265f * 550.0f * t);
    }
    run(8, 1);
    double corr_sl_bl = 0.0, corr_sr_br = 0.0;
    double sl2 = 0.0, bl2 = 0.0, sr2 = 0.0, br2 = 0.0, slbl = 0.0, srbr = 0.0;
    bool exact = true;
    for (int i = 0; i < frames; ++i) {
        const size_t b = (size_t)i * 8;
        const float l = src[b], r = src[b + 1];
        if (std::fabs(out[b] - l * n) >= 2e-5f ||
            std::fabs(out[b + 1] - r * n) >= 2e-5f ||
            std::fabs(out[b + 2] - (l + r) * k * n) >= 2e-5f ||
            std::fabs(out[b + 4] - l * k * n) >= 2e-5f ||
            std::fabs(out[b + 5] - r * k * n) >= 2e-5f ||
            std::fabs(out[b + 6] - l * k * n) >= 2e-5f ||
            std::fabs(out[b + 7] - r * k * n) >= 2e-5f) {
            exact = false;
        }
        sl2 += (double)out[b + 4] * out[b + 4];
        bl2 += (double)out[b + 6] * out[b + 6];
        sr2 += (double)out[b + 5] * out[b + 5];
        br2 += (double)out[b + 7] * out[b + 7];
        slbl += (double)out[b + 4] * out[b + 6];
        srbr += (double)out[b + 5] * out[b + 7];
    }
    Check(exact, "matrix coeff: stereo fill=1 exact FL/FR/C/SL/SR/BL/BR");
    if (sl2 > 0 && bl2 > 0) corr_sl_bl = slbl / std::sqrt(sl2 * bl2);
    if (sr2 > 0 && br2 > 0) corr_sr_br = srbr / std::sqrt(sr2 * br2);
    Check(std::fabs(corr_sl_bl - 1.0) < 1e-6 &&
          std::fabs(corr_sr_br - 1.0) < 1e-6,
          "matrix coeff: 7.1 SL=BL and SR=BR same-side identity");

    // 7ch (6.1) stereo source: fill=0 must not synthesize BC from silence;
    // fill=1 writes BC=(L+R)*0.5*k*n.
    std::fill(src.begin(), src.end(), 0.0f);
    for (int i = 0; i < frames; ++i) {
        src[(size_t)i * 7] = 0.25f;
        src[(size_t)i * 7 + 1] = 0.125f;
    }
    run(7, 0);
    Check(std::fabs(out[6]) < 1e-6f && std::fabs(out[2]) < 1e-6f &&
          std::fabs(out[4]) < 1e-6f && std::fabs(out[5]) < 1e-6f &&
          std::fabs(out[0] - 0.25f * n) < 1e-5f,
          "matrix coeff: 7ch stereo fill=0 keeps BC/C/surround silent");
    run(7, 1);
    Check(std::fabs(out[6] - (0.25f + 0.125f) * 0.5f * k * n) < 1e-5f,
          "matrix coeff: 7ch stereo fill=1 writes BC at half sum");
    auradsp_destroy(h);
}

void test_compressor_mb_96k() {
    auto h = auradsp_create(96000.0f, 512);
    Check(h != nullptr, "create 96k MB compressor");
    if (!h) return;
    int one = 1, zero = 0;
    // ASIO 紧凑通道：49 个段值必须被解析并钳制。
    std::string pack;
    for (int b = 0; b < 7; ++b) {
        if (b) pack += ',';
        pack += "-30,5.0,6.0,0.03,0.20,0,1,1";
    }
    Check(auradsp_set_param(h, "comp.bandpack", pack.c_str(),
                            (uint32_t)pack.size() + 1) == AURADSP_OK &&
          h->p.comp_band_thr[0].load() == -30.0f &&
          h->p.comp_band_knee[0].load() == 6.0f &&
          h->p.comp_band_solo[0].load() == 1,
          "comp.bandpack must parse 56 band values");
    auradsp_set_param(h, "comp.enable", &one, 4);
    auradsp_set_param(h, "comp.mb_enable", &one, 4);
    for (int b = 1; b <= 7; ++b) {
        char id[48];
        snprintf(id, sizeof(id), "comp.band%d.enable", b);
        auradsp_set_param(h, id, &one, 4);
        snprintf(id, sizeof(id), "comp.band%d.solo", b);
        auradsp_set_param(h, id, &zero, 4);
        snprintf(id, sizeof(id), "comp.band%d.mute", b);
        auradsp_set_param(h, id, &zero, 4);
    }
    float thr = -48.0f, ratio = 20.0f, pass = 0.0f, unity = 1.0f;
    auradsp_set_param(h, "comp.band1.threshold", &thr, 4);
    auradsp_set_param(h, "comp.band1.ratio", &ratio, 4);
    float knee = 6.0f;
    auradsp_set_param(h, "comp.band1.knee", &knee, 4);
    Check(h->p.comp_band_knee[0].load() == 6.0f,
          "comp.band1.knee must roundtrip");
    for (int b = 2; b <= 7; ++b) {
        char id[48];
        snprintf(id, sizeof(id), "comp.band%d.threshold", b);
        auradsp_set_param(h, id, &pass, 4);
        snprintf(id, sizeof(id), "comp.band%d.ratio", b);
        auradsp_set_param(h, id, &unity, 4);
    }
    auto peak_at = [&](float freq) {
        float in[512 * 2], out[512 * 2];
        double phase = 0.0;
        float peak = 0.0f;
        for (int b = 0; b < 80; ++b) {
            for (int i = 0; i < 512; ++i) {
                in[i * 2] = in[i * 2 + 1] = (float)(0.5 * std::sin(phase));
                phase += 2.0 * 3.141592653589793 * freq / 96000.0;
            }
            auradsp_process(h, in, out, 512);
            if (b >= 76) {
                for (int i = 0; i < 512; ++i)
                    peak = (std::max)(peak, std::fabs(out[i * 2]));
            }
        }
        return peak;
    };
    const float low = peak_at(60.0f);
    /* 2026-12-18 审查：comp_gr_band 每块在 CompressorProcessBlockStart 重置，
     * 必须在“60Hz 这一轮”的最后跨块后立刻快照；原断言放在 peak_at(1000Hz)
     * 之后，最后一个块是 1kHz、band0/band6 都不压缩，断言恒红（25b95b7d
     * 新增断言时的位置错误，非遥测 bug）。 */
    const float grBand0At60 = h->jdsp.comp_gr_band[0];
    const float grBand6At60 = h->jdsp.comp_gr_band[6];
    const float high = peak_at(1000.0f);
    Check(low < high * 0.6f && high > 0.4f,
          "96k MB audio must compress 60Hz and pass 1kHz");
    Check(grBand0At60 > 0.05f && grBand6At60 < 0.01f,
          "per-band GR must report band-0 reduction and leave band-6 at 0");
    auradsp_destroy(h);
}

void test_compressor_gr_units() {
    auradsp_handle h = auradsp_create(48000.0f, 512);
    Check(h != nullptr, "create compressor GR units engine");
    if (!h) return;
    auto set_i = [&](const char* id, int v) {
        return auradsp_set_param(h, id, &v, 4) == AURADSP_OK;
    };
    auto set_f = [&](const char* id, float v) {
        return auradsp_set_param(h, id, &v, 4) == AURADSP_OK;
    };
    Check(set_i("comp.enable", 1) && set_i("comp.mb_enable", 0) &&
              set_i("comp.tfresolution", 3) && set_i("comp.granularity", 0),
          "compressor tf-resolution=3 setup");
    Check(set_f("comp.threshold", -18.0f) && set_f("comp.ratio", 4.0f) &&
              set_f("comp.knee", 0.0f) && set_f("comp.mix", 1.0f),
          "compressor GR threshold/ratio setup");
    auto set_gains = [&](float gain) {
        for (int b = 1; b <= 7; ++b) {
            char id[32];
            snprintf(id, sizeof(id), "comp.gain%d", b);
            set_f(id, gain);
        }
    };
    auto run_tone = [&](float amp, int blocks) {
        std::vector<float> in(512 * 2), out(512 * 2);
        double phase = 0.0;
        for (int b = 0; b < blocks; ++b) {
            for (int i = 0; i < 512; ++i) {
                const float v = amp * (float)std::sin(phase);
                in[i * 2] = in[i * 2 + 1] = v;
                phase += 2.0 * 3.141592653589793 * 1000.0 / 48000.0;
            }
            auradsp_process(h, in.data(), out.data(), 512);
        }
    };

    set_gains(-0.35f);
    run_tone(0.5f, 40);
    Check(h->jdsp.comp_gr > 0.1f,
          "tf-resolution=3 compression must publish positive GR");

    set_gains(0.35f);
    run_tone(0.5f, 40);
    Check(h->jdsp.comp_gr > 0.1f,
          "legacy positive band weights must be ignored (uniform -1.0 compression)");

    set_gains(-0.35f);
    run_tone(0.01f, 60);
    Check(h->jdsp.comp_gr < 0.01f,
          "below-threshold steady tone must publish zero GR");
    auradsp_destroy(h);
}

void test_compressor_commit_continuity() {
    auradsp_handle h = auradsp_create(48000.0f, 512);
    Check(h != nullptr, "create compressor continuity engine");
    if (!h) return;
    int one = 1, zero = 0;
    Check(auradsp_set_param(h, "comp.enable", &one, 4) == AURADSP_OK,
          "continuity: comp enable");
    Check(auradsp_set_param(h, "comp.mb_enable", &zero, 4) == AURADSP_OK,
          "continuity: comp single-band");
    float mix = 0.0f, thr = -18.0f, ratio = 4.0f, attack = 0.14f;
    Check(auradsp_set_param(h, "comp.tfresolution", &one, 4) == AURADSP_OK,
          "continuity: tf=1");
    Check(auradsp_set_param(h, "comp.mix", &mix, 4) == AURADSP_OK,
          "continuity: dry mix");
    Check(auradsp_set_param(h, "comp.threshold", &thr, 4) == AURADSP_OK &&
              auradsp_set_param(h, "comp.ratio", &ratio, 4) == AURADSP_OK &&
              auradsp_set_param(h, "comp.attack", &attack, 4) == AURADSP_OK,
          "continuity: comp params");

    std::vector<float> in(512 * 2);
    std::vector<float> out(512 * 2);
    double phase = 0.0;
    auto run_block = [&]() {
        for (int i = 0; i < 512; ++i) {
            const float v = 0.5f * (float)std::sin(phase);
            in[i * 2] = in[i * 2 + 1] = v;
            phase += 2.0 * 3.141592653589793 * 1000.0 / 48000.0;
        }
        auradsp_process(h, in.data(), out.data(), 512);
    };
    for (int b = 0; b < 80; ++b) run_block();

    auto check_last_block = [&](const char* what) {
        float maxStep = 0.0f;
        double sumSq = 0.0;
        float prev = out[0];
        for (int i = 0; i < 512; ++i) {
            const float v = out[i * 2];
            maxStep = (std::max)(maxStep, std::fabs(v - prev));
            sumSq += (double)v * v;
            prev = v;
        }
        const double rms = std::sqrt(sumSq / 512.0);
        Check(maxStep < 0.2f && rms > 0.2,
              (std::string(what) + " must not replay/drop a hop or insert silence"
               + " maxStep=" + std::to_string(maxStep)
               + " rms=" + std::to_string(rms)).c_str());
    };

    /* 非 Init 路径：改 ratio 不应破坏输出 FIFO/相位。 */
    float ratio2 = 5.0f;
    Check(auradsp_set_param(h, "comp.ratio", &ratio2, 4) == AURADSP_OK,
          "continuity: ratio commit");
    run_block();
    check_last_block("non-Init ratio commit");

    /* 非 Init 路径：改 attack 不应触发 FFT Init/启动静音。 */
    float attack2 = 0.03f;
    Check(auradsp_set_param(h, "comp.attack", &attack2, 4) == AURADSP_OK,
          "continuity: attack commit");
    run_block();
    check_last_block("attack commit");
    auradsp_destroy(h);
}

void test_compressor_granularity_map() {
    auradsp_handle h = auradsp_create(48000.0f, 512);
    Check(h != nullptr, "create compressor granularity engine");
    if (!h) return;
    int one = 1;
    int tf3 = 3;
    Check(auradsp_set_param(h, "comp.enable", &one, 4) == AURADSP_OK,
          "granularity: comp enable");
    Check(auradsp_set_param(h, "comp.tfresolution", &tf3, 4) == AURADSP_OK,
          "granularity: tfresolution=3");
    float alpha[5] = {};
    for (int g = 0; g <= 4; ++g) {
        int gg = g;
        Check(auradsp_set_param(h, "comp.granularity", &gg, 4) == AURADSP_OK,
              "granularity: set 0..4");
        apply_comp(h);
        Check(h->jdsp.compActive[0][0] != nullptr,
              "granularity: active compander published");
        if (h->jdsp.compActive[0][0] != nullptr)
            alpha[g] = h->jdsp.compActive[0][0]->alpha;
    }
    Check(alpha[3] > 0.0f, "granularity: base alpha positive");
    if (alpha[3] > 0.0f) {
        Check(std::fabs(alpha[0] / alpha[3] - 0.90f) < 1e-4f,
              "granularity 0 rate scale must be 0.90");
        Check(std::fabs(alpha[1] / alpha[3] - 0.95f) < 1e-4f,
              "granularity 1 rate scale must be 0.95");
        Check(std::fabs(alpha[2] / alpha[3] - 0.99f) < 1e-4f,
              "granularity 2 rate scale must be 0.99");
        Check(std::fabs(alpha[4] / alpha[3] - 1.00f) < 1e-4f,
              "granularity 4 rate scale must be 1.00");
    }
    auradsp_destroy(h);
}

void test_compressor_commit_retry() {
    auto h = std::make_unique<auradsp_handle_s>();
    h->sample_rate = 48000.0f;
    JamesDSPGlobalMemoryAllocation();
    if (JamesDSPInit(&h->jdsp, 64, 48000.0f) != 1) {
        Check(false, "init legacy core for compressor commit retry");
        JamesDSPGlobalMemoryDeallocation();
        return;
    }

    const double freqs[7] = {95.0, 200.0, 400.0, 800.0, 1600.0, 3400.0, 7500.0};
    const double gains[7] = {-0.35f, -0.3f, -0.25f, -0.2f, -0.15f, -0.1f, -0.05f};
    for (int i = 0; i < 7; ++i) {
        h->p.comp_freq[i].store((float)freqs[i], std::memory_order_relaxed);
        h->p.comp_gain[i].store((float)gains[i], std::memory_order_relaxed);
    }
    h->p.comp_enable.store(1, std::memory_order_relaxed);
    h->p.comp_threshold.store(-12.0f, std::memory_order_relaxed);
    h->p.comp_ratio.store(8.0f, std::memory_order_relaxed);
    h->p.comp_granularity.store(1, std::memory_order_relaxed);
    h->p.comp_tfresolution.store(3, std::memory_order_relaxed);

    FFTCompander* before[AURA_COMP_CHANNELS];
    for (int ch = 0; ch < AURA_COMP_CHANNELS; ++ch)
        before[ch] = h->jdsp.compActive[0][ch];

    // Deterministic -4 after seven channels publish: no timing race and no production hook.
    h->jdsp.compActive[0][AURA_COMP_CHANNELS - 1] = nullptr;
    apply_comp(h.get());
    bool published = true;
    for (int ch = 0; ch < AURA_COMP_CHANNELS - 1; ++ch) {
        published = published && h->jdsp.compActive[0][ch] != before[ch] &&
                    h->jdsp.compActive[0][ch]->thresholdDb == -12.0f &&
                    h->jdsp.compActive[0][ch]->ratio == 8.0f;
    }
    Check(published, "failed commit must retain channels already published");
    Check(h->jdsp.compActive[0][AURA_COMP_CHANNELS - 1] == nullptr,
          "failure point must remain unpublished");
    Check(h->jdsp.compEnabled == 0,
          "failed commit must not newly enable the compressor");
    Check(h->jdsp.compForceRefresh == 1,
          "failed commit must request a retry");
    CompressorEnable(&h->jdsp, 1);
    Check(h->jdsp.compEnabled == 0,
          "legacy enable must also stay disabled after a failed refresh");
    Check(h->jdsp.compForceRefresh == 1,
          "legacy enable must preserve the retry request after failure");

    float input[64];
    float output[64];
    for (int i = 0; i < 64; ++i)
        input[i] = 0.1f * std::sin(2.0f * 3.14159265358979f * 1000.0f * i / 48000.0f);
    bool bypassFinite = true;
    for (int ch = 0; ch < AURA_COMP_CHANNELS; ++ch) {
        CompressorProcessChannel(&h->jdsp, 0, ch, input, output, 64,
                                 h->jdsp.compEnabled);
        for (int i = 0; i < 64; ++i)
            bypassFinite = bypassFinite && std::isfinite(output[i]) && output[i] == input[i];
    }
    Check(bypassFinite, "disabled compressor must bypass with finite output after failure");

    h->jdsp.compActive[0][AURA_COMP_CHANNELS - 1] = before[AURA_COMP_CHANNELS - 1];
    h->p.comp_threshold.store(-6.0f, std::memory_order_relaxed);
    h->p.comp_ratio.store(2.0f, std::memory_order_relaxed);
    apply_comp(h.get());
    Check(h->jdsp.compEnabled == 1 && h->jdsp.compForceRefresh == 0,
          "retry must enable the compressor only after all channels publish");
    bool converged = true;
    for (int ch = 0; ch < AURA_COMP_CHANNELS; ++ch) {
        converged = converged && h->jdsp.compActive[0][ch] != nullptr &&
                    h->jdsp.compActive[0][ch]->thresholdDb == -6.0f &&
                    h->jdsp.compActive[0][ch]->ratio == 2.0f;
#if AURA_COMP_DUAL_TABLE
        /* 48k 同率短路：设备集别名工作集同槽。 */
        converged = converged &&
                    h->jdsp.compActive[1][ch] == h->jdsp.compActive[0][ch];
#endif
    }
    Check(converged, "retry must converge already-published and pending channels");

    bool processedFinite = true;
    for (int ch = 0; ch < AURA_COMP_CHANNELS; ++ch) {
        CompressorProcessChannel(&h->jdsp, 0, ch, input, output, 64, 1);
        for (float sample : output)
            processedFinite = processedFinite && std::isfinite(sample);
    }
    Check(processedFinite, "retried compressor must produce finite output on every channel");

    JamesDSPFree(&h->jdsp);
    JamesDSPGlobalMemoryDeallocation();
}
}

/* R-E02: convolver allocation-failure injection.
 * A failed (OOM) IR reload must retain the previous IR and keep the
 * output bit-identical; the RT process path must never consume the
 * injection countdown (it performs no convolver-path allocation);
 * oversized / illegal block lengths are rejected at create and
 * clamped at process. */
bool write_float_wav(const char* path, int sample_rate, int frames) {
    std::ofstream f(path, std::ios::binary);
    if (!f) return false;
    const int ch = 2;
    const int data_bytes = frames * ch * 4;
    auto w32 = [&](uint32_t v) { f.write((const char*)&v, 4); };
    auto w16 = [&](uint16_t v) { f.write((const char*)&v, 2); };
    f.write("RIFF", 4); w32((uint32_t)(36 + data_bytes)); f.write("WAVE", 4);
    f.write("fmt ", 4); w32(16); w16(3); w16((uint16_t)ch);
    w32((uint32_t)sample_rate); w32((uint32_t)(sample_rate * ch * 4));
    w16((uint16_t)(ch * 4)); w16(32);
    f.write("data", 4); w32((uint32_t)data_bytes);
    for (int i = 0; i < frames; ++i) {
        float l = 0.0f, r = 0.0f;
        if (i == 0) { l = 1.0f; r = 0.8f; }
        if (i == 10) { l = 0.5f; }
        f.write((const char*)&l, 4);
        f.write((const char*)&r, 4);
    }
    return f.good();
}

void test_convolver_alloc_failure() {
    /* PLT-07: fixture names carry the pid so parallel ctest runs (or a
     * stale file from a crashed run) cannot collide in the CWD. */
#if defined(_WIN32)
    const long pid = (long)_getpid();
#else
    const long pid = (long)getpid();
#endif
    const std::string ir48_name =
        "conv_alloc_ir48_" + std::to_string(pid) + ".wav";
    const std::string ir44_name =
        "conv_alloc_ir44_" + std::to_string(pid) + ".wav";
    const char* ir48 = ir48_name.c_str();
    const char* ir44 = ir44_name.c_str();
    const bool wrote48 = write_float_wav(ir48, 48000, 128);
    const bool wrote44 = write_float_wav(ir44, 44100, 128);
    Check(wrote48, "write 48k IR fixture");
    Check(wrote44, "write 44.1k IR fixture");
    if (!wrote48 || !wrote44) {
        std::remove(ir48);
        std::remove(ir44);
        return;
    }

    auto set_i = [](auradsp_handle h, const char* id, int v) {
        return auradsp_set_param(h, id, &v, 4);
    };
    auto set_f = [](auradsp_handle h, const char* id, float v) {
        return auradsp_set_param(h, id, &v, 4);
    };
    auto set_path = [](auradsp_handle h, const char* p) {
        return auradsp_set_param(h, "convolver.ir.path", p,
                                 (uint32_t)std::strlen(p));
    };
    auto get_i = [](auradsp_handle h, const char* id) {
        int32_t v = -1;
        auradsp_get_param(h, id, &v, 4);
        return v;
    };
    const int kBlocks = 6, kBlock = 512;
    auto run_sequence = [&](auradsp_handle h, std::vector<float>& out) {
        out.assign((size_t)kBlocks * kBlock * 2, 0.0f);
        std::vector<float> in((size_t)kBlock * 2, 0.0f);
        in[0] = 1.0f; in[1] = 1.0f;
        for (int b = 0; b < kBlocks; ++b) {
            auradsp_process(h, in.data(),
                            out.data() + (size_t)b * kBlock * 2, kBlock);
            std::fill(in.begin(), in.end(), 0.0f);
        }
    };
    auto load_and_enable = [&](const char* path) {
        auradsp_handle h = auradsp_create(48000.0f, kBlock);
        if (!h) return h;
        set_path(h, path);
        set_i(h, "convolver.enable", 1);
        set_f(h, "convolver.mix", 1.0f);
        return h;
    };

    /* Reference: fresh engine, IR loaded, fixed impulse sequence. */
    auradsp_handle ref = load_and_enable(ir48);
    Check(ref != nullptr, "create reference engine");
    /* PLT-07: bail out cleanly instead of dereferencing a null handle /
     * empty ref_out and masking the real failure with a crash. */
    if (!ref) {
        std::remove(ir48);
        std::remove(ir44);
        return;
    }
    const bool ref_ready = get_i(ref, "convolver.ready") == 1;
    Check(ref_ready, "reference IR ready");
    Check(get_i(ref, "convolver.ir.frames") == 128, "reference IR frames");
    if (!ref_ready) {
        auradsp_destroy(ref);
        std::remove(ir48);
        std::remove(ir44);
        return;
    }
    std::vector<float> ref_out;
    run_sequence(ref, ref_out);
    double tail = 0.0;
    for (size_t i = 2; i < ref_out.size() && i < (size_t)kBlock * 2; ++i)
        tail += (double)ref_out[i] * ref_out[i];
    Check(tail > 1e-4, "convolver tail present (IR echo audible)");

    /* RT path consumes no convolver-path allocation. */
    g_conv_alloc_fail_countdown.store(5);
    {
        std::vector<float> scratch;
        if (ref) run_sequence(ref, scratch);
    }
    Check(g_conv_alloc_fail_countdown.load() == 5,
          "process path must not consume the alloc-failure countdown");
    g_conv_alloc_fail_countdown.store(0);

    /* Failure at each allocation point retains the old IR exactly. */
    for (int arm : {1, 2, 3}) {
        auradsp_handle h = load_and_enable(ir48);
        Check(h != nullptr, "create victim engine");
        if (!h) continue;
        g_conv_alloc_fail_countdown.store(arm);
        const auradsp_status st = set_path(h, ir48);
        Check(st == AURADSP_E_IO, "injected OOM reload returns E_IO");
        Check(g_conv_alloc_fail_countdown.load() == 0,
              "countdown fully consumed by the failed reload");
        Check(get_i(h, "convolver.ready") == 1,
              "old IR retained after injected OOM");
        Check(get_i(h, "convolver.ir.frames") == 128,
              "old IR metadata retained after injected OOM");
        std::vector<float> out;
        run_sequence(h, out);
        bool identical = out.size() == ref_out.size();
        for (size_t i = 0; identical && i < out.size(); ++i)
            identical = std::fabs(out[i] - ref_out[i]) < 1e-6f;
        Check(identical, "output bit-identical after failed reload");
        auradsp_destroy(h);
    }

    /* P-089（T3，2026-12-17）：post-destructor rebuild failure must be
     * reported as E_STATE and clear metadata (not "old IR retained"). */
    {
        auradsp_handle h = load_and_enable(ir48);
        Check(h != nullptr, "create post-destructor victim engine");
        if (h) {
            auraConvolverTestFailAfterDestructor = 1;
            const auradsp_status st = set_path(h, ir48);
            Check(st == AURADSP_E_STATE,
                  "post-destructor failure returns E_STATE");
            Check(auraConvolverTestFailAfterDestructor == 0,
                  "post-destructor failure hook consumed");
            Check(get_i(h, "convolver.ready") == 0,
                  "convolver.ready cleared after post-destructor failure");
            Check(get_i(h, "convolver.ir.frames") == 0,
                  "convolver.ir.frames cleared after post-destructor failure");
            Check(get_i(h, "convolver.ir.channels") == 0,
                  "convolver.ir.channels cleared after post-destructor failure");
            std::vector<float> out;
            run_sequence(h, out);
            bool finite = !out.empty();
            for (float v : out) finite = finite && std::isfinite(v);
            Check(finite, "output finite after post-destructor failure");
            auradsp_destroy(h);
        }
    }

    /* Resample-buffer failure (44.1k file on a 48k engine, arm=4:
     * pbuf / file bytes / decode / resample) also retains. */
    {
        auradsp_handle h = load_and_enable(ir48);
        Check(h != nullptr, "create resample victim engine");
        if (h) {
            g_conv_alloc_fail_countdown.store(4);
            const auradsp_status st = set_path(h, ir44);
            Check(st == AURADSP_E_IO, "resample OOM returns E_IO");
            Check(get_i(h, "convolver.ready") == 1,
                  "old IR retained after resample OOM");
            Check(get_i(h, "convolver.ir.frames") == 128,
                  "old IR frames retained after resample OOM");
            /* Disarmed reload (the refresh path) succeeds afterwards. */
            Check(set_path(h, ir44) == AURADSP_OK,
                  "reload succeeds once injection is disarmed");
            Check(get_i(h, "convolver.ir.frames") == 140,
                  "resampled IR frames after successful refresh");
            auradsp_destroy(h);
        }
    }

    /* Non-OOM failures keep the existing unload behaviour: only
     * allocation failure retains the old IR (R-E02 scope). */
    {
        auradsp_handle h = load_and_enable(ir48);
        Check(h != nullptr, "create io victim engine");
        if (h) {
            const auradsp_status st = set_path(h, "no_such_ir_file.wav");
            Check(st == AURADSP_E_IO, "missing file returns E_IO (io)");
            Check(get_i(h, "convolver.ready") == 0,
                  "non-OOM load failure still unloads the old IR");
            auradsp_destroy(h);
        }
    }

    /* Oversized / illegal block lengths. */
    Check(auradsp_create(48000.0f, 0) == nullptr, "block 0 rejected");
    Check(auradsp_create(48000.0f, -5) == nullptr, "negative block rejected");
    Check(auradsp_create(48000.0f, 16385) == nullptr,
          "block above desktop max rejected");
    Check(auradsp_create(48000.0f, 1 << 20) == nullptr,
          "1M block rejected");
    {
        auradsp_handle h = auradsp_create(48000.0f, kBlock);
        Check(h != nullptr, "create clamp engine");
        if (h) {
            std::vector<float> in((size_t)8192 * 2, 0.25f);
            std::vector<float> out((size_t)8192 * 2, 0.0f);
            auradsp_process(h, in.data(), out.data(), 8192);
            bool finite = true;
            for (int i = 0; i < kBlock * 2; ++i)
                finite = finite && std::isfinite(out[i]);
            Check(finite, "oversized process call clamped, output finite");
            auradsp_destroy(h);
        }
    }

    if (ref) auradsp_destroy(ref);
    std::remove(ir48);
    std::remove(ir44);
}

/* 2026-12-18（审查 H-2）：HRIR staging 的控制↔音频握手契约。
 * 控制线程只能在（无待消费提交 && RT 未在拷贝）时写 staging；RT 拷贝期间
 * inflight=1，控制侧 load 必须返回 E_STATE，而不是并发写同一组 float。 */
int RunHrtfStagingHandshake() {
    int failures = 0;
    auradsp_handle h = auradsp_create(48000.0f, 512);
    Check(h != nullptr, "create HRIR handshake engine");
    if (!h) return failures;

    float dirs[4] = {0.0f, 0.0f, 90.0f, 0.0f};
    std::vector<float> left(32, 0.0f);
    std::vector<float> right(32, 0.0f);
    left[4] = 1.0f;
    right[4] = 1.0f;
    auto load = [&]() {
        return auradsp_hrtf_load(h, dirs, left.data(), right.data(), 2, 16, 48000);
    };

    Check(load() == AURADSP_OK, "first HRIR load accepted");
    /* RV18-ENG-07：无音频块在途时 load 同步 drain，info 立即可见，
     * 第二次导入不再恒 E_STATE（暂停态导入可用）。 */
    {
        int c0 = 0, t0 = 0, r0 = 0;
        auradsp_hrtf_info(h, &c0, &t0, &r0);
        Check(c0 == 2 && t0 == 16 && r0 == 48000,
              "idle load drains synchronously (info visible, no process)");
    }
    Check(load() == AURADSP_OK,
          "second idle load accepted after synchronous drain");
    /* 模拟提交已挂起未消费：控制侧必须拒绝写 staging。 */
    h->hrtf_commit_req.store(true, std::memory_order_relaxed);
    Check(load() == AURADSP_E_STATE,
          "load refused while a commit is pending");

    /* 模拟“RT 已取走提交、正在拷贝 staging”的窗口：控制侧必须拒绝。 */
    h->hrtf_commit_req.store(false, std::memory_order_relaxed);
    h->hrtf_commit_inflight.store(1, std::memory_order_relaxed);
    Check(load() == AURADSP_E_STATE,
          "load refused while the RT copy is in flight");

    h->hrtf_commit_inflight.store(0, std::memory_order_relaxed);
    Check(load() == AURADSP_OK, "load accepted after the RT copy finishes");

    spatial_hrtf_commit_pending(h);
    int count = 0, taps = 0, rate = 0;
    auradsp_hrtf_info(h, &count, &taps, &rate);
    Check(count == 2 && taps == 16 && rate == 48000,
          "imported profile visible via hrtf_info");
    Check(h->hrtf_commit_inflight.load() == 0,
          "RT consumer clears the in-flight flag");

    /* 2026-12-18（审查 M-8）：spatial.enable=0 时导入也必须被块首消费。 */
    int zero = 0;
    Check(auradsp_set_param(h, "spatial.enable", &zero, 4) == AURADSP_OK,
          "spatial.enable=0 accepted");
    left.assign(32, 0.0f);
    right.assign(32, 0.0f);
    left[7] = 1.0f;
    right[7] = 1.0f;
    Check(auradsp_hrtf_load(h, dirs, left.data(), right.data(), 1, 16, 48000) ==
              AURADSP_OK,
          "load accepted while spatial is disabled");
    std::vector<float> in(512 * 2, 0.0f);
    std::vector<float> out(512 * 2, 0.0f);
    auradsp_process(h, in.data(), out.data(), 512);
    int count2 = 0, taps2 = 0, rate2 = 0;
    auradsp_hrtf_info(h, &count2, &taps2, &rate2);
    Check(count2 == 1 && taps2 == 16 && rate2 == 48000,
          "process entry consumes the HRIR commit even with spatial off");
    Check(auradsp_hrtf_load(h, dirs, left.data(), right.data(), 2, 16, 48000) ==
              AURADSP_OK,
          "a later load no longer hits a permanent E_STATE");

    /* RV27-B-09：异采样率导入在控制线程预重采样，staging 即引擎
     * 采样率（RT commit 只拷贝）；active 数值与原 commit 内重采样
     * 同式：16 taps@44.1k → 17 taps@48k，冲激在 tap4，步长 15/16，
     * dst[4]=interp(3.75)=0.75、dst[5]=interp(4.6875)=0.3125。 */
    left.assign(16, 0.0f);
    right.assign(16, 0.0f);
    left[4] = 1.0f;
    right[4] = 1.0f;
    Check(auradsp_hrtf_load(h, dirs, left.data(), right.data(), 1, 16, 44100) ==
              AURADSP_OK,
          "RV27-B-09: cross-rate HRIR load accepted");
    int count3 = 0, taps3 = 0, rate3 = 0;
    auradsp_hrtf_info(h, &count3, &taps3, &rate3);
    Check(count3 == 1 && taps3 == 17 && rate3 == 48000,
          "RV27-B-09: info reports resampled taps at engine rate");
    Check(h->hrtf_stage_rate.load(std::memory_order_relaxed) == 48000 &&
              h->hrtf_stage_taps.load(std::memory_order_relaxed) == 17,
          "RV27-B-09: staging already at engine rate (RT copies only)");
    Check(std::fabs(h->hrtf_l[0][4] - 0.75f) < 1e-6f &&
              std::fabs(h->hrtf_l[0][5] - 0.3125f) < 1e-6f,
          "RV27-B-09: resampled tap values match linear interpolation");

    auradsp_destroy(h);
    return failures;
}

/* 2026-12-21（批 F 防御档）：ENG-16 / ENG-19 / ENG-20 / ENG-22 / ENG-26 /
 * ENG-27 / ENG-29 / L-4 八条断言。每条都钉住一种「合法输入之外」的输入不
 * 能把状态 poisoned 或让音频线程停摆。 */
int RunBatchFGuards() {
    /* ---- ENG-16：dyneq 搁架 S 钳回合法域，极点恒在单位圆内 ----
     * 旧实现被开方数 <= 0 时 alpha=0 → a2=1（临界稳定，冲激不衰减）。 */
    {
        const double fs = 48000.0;
        const double s_list[] = {0.0, 1e-9, 0.1, 0.7071067811865476, 1.0,
                                 2.0, 100.0, 1e9, -1.0, (double)NAN,
                                 (double)INFINITY};
        const double g_list[] = {-24.0, -6.0, 0.0, 6.0, 24.0};
        const double f_list[] = {100.0, 1000.0, 10000.0};
        bool all_finite = true, all_stable = true;
        for (int hi = 0; hi < 2; ++hi) {
            for (double g : g_list) {
                for (double s : s_list) {
                    for (double f : f_list) {
                        double b0, b1, b2, a1, a2;
                        dyneq_shelf_coeffs_for_test(hi, f, fs, s, g,
                                                    &b0, &b1, &b2, &a1, &a2);
                        all_finite = all_finite && std::isfinite(b0) &&
                                     std::isfinite(b1) && std::isfinite(b2) &&
                                     std::isfinite(a1) && std::isfinite(a2);
                        /* Jury 判据：1 + a1 z^-1 + a2 z^-2 的极点都在单位圆内 */
                        all_stable = all_stable && std::fabs(a2) < 1.0 &&
                                     1.0 + a1 + a2 > 0.0 &&
                                     1.0 - a1 + a2 > 0.0;
                    }
                }
            }
        }
        Check(all_finite, "ENG-16 shelf coeffs finite for out-of-domain S");
        Check(all_stable, "ENG-16 shelf poles strictly inside unit circle");
    }

    /* ---- ENG-19：hrtf_info 三元组原子快照 + inflight 自愈出口 ---- */
    {
        auradsp_handle h = auradsp_create(48000.0f, 512);
        Check(h != nullptr, "create engine for ENG-19");
        if (h) {
            float dirs[4] = {0.0f, 0.0f, 90.0f, 0.0f};
            std::vector<float> left(32, 0.0f), right(32, 0.0f);
            left[4] = 1.0f;
            right[4] = 1.0f;
            auto load = [&]() {
                return auradsp_hrtf_load(h, dirs, left.data(), right.data(),
                                         2, 16, 48000);
            };
            Check(load() == AURADSP_OK, "ENG-19 initial load");
            int c = 0, t = 0, r = 0;
            auradsp_hrtf_info(h, &c, &t, &r);
            Check(c == 2 && t == 16 && r == 48000, "ENG-19 info reflects load");

            /* 三元组来自一次发布：把影子 count 改成 77，info 仍读 meta。 */
            h->hrtf_active_count.store(77, std::memory_order_relaxed);
            auradsp_hrtf_info(h, &c, &t, &r);
            Check(c == 2 && t == 16 && r == 48000,
                  "ENG-19 info is served from the atomic meta triple");
            h->hrtf_active_count.store(2, std::memory_order_relaxed);

            /* inflight 卡死：**所有权不得被超时撤销**——撤销会让控制侧与仍在
             * 拷贝的 RT 线程并发写/读同一组 staging float（Codex 评审 P2，
             * 2026-12-21）。超时只留痕并继续拒绝写 staging；拷贝者退出后
             * 作用域守卫自然归零，导入即可恢复。 */
            h->hrtf_commit_inflight.store(1, std::memory_order_relaxed);
            h->hrtf_inflight_since_ms.store(0, std::memory_order_relaxed);
            Check(load() == AURADSP_E_STATE,
                  "ENG-19 first observation of inflight still refuses");
            Check(h->hrtf_inflight_since_ms.load(std::memory_order_relaxed) != 0,
                  "ENG-19 inflight observation time recorded");
            const uint64_t now = auradsp::platform::now_ms();
            h->hrtf_inflight_since_ms.store(
                now > 6000 ? now - 6000 : 1, std::memory_order_relaxed);
            Check(load() == AURADSP_E_STATE,
                  "ENG-19 stuck inflight keeps refusing (ownership not revoked)");
            Check(h->hrtf_commit_inflight.load(std::memory_order_relaxed) == 1,
                  "ENG-19 stuck inflight ownership stays with the copier");
            Check(std::strstr(h->last_error, "stuck commit-inflight") != nullptr,
                  "ENG-19 stuck inflight leaves a diagnostic");

            /* 正常 inflight 窗口内（刚置位）不会误伤。 */
            h->hrtf_commit_inflight.store(1, std::memory_order_relaxed);
            h->hrtf_inflight_since_ms.store(0, std::memory_order_relaxed);
            Check(load() == AURADSP_E_STATE, "ENG-19 inflight window refused");
            h->hrtf_commit_inflight.store(0, std::memory_order_relaxed);
            Check(load() == AURADSP_OK, "ENG-19 clear allows load again");
            auradsp_destroy(h);
        }
    }

    /* ---- ENG-20：enable / 掩码钩子同值重写不请求 RT 状态重置 ---- */
    {
        auradsp_handle h = auradsp_create(48000.0f, 512);
        Check(h != nullptr, "create engine for ENG-20");
        if (h) {
            auto set_i32 = [&](const char* id, int32_t v) {
                return auradsp_set_param(h, id, &v, 4);
            };
            h->front_state_reset_req.store(0, std::memory_order_relaxed);
            int32_t gate = 0;
            Check(auradsp_get_param(h, "gate.enable", &gate, 4) == AURADSP_OK,
                  "ENG-20 read gate.enable");
            Check(set_i32("gate.enable", gate) == AURADSP_OK,
                  "ENG-20 same-value gate.enable accepted");
            Check(h->front_state_reset_req.load(std::memory_order_relaxed) == 0,
                  "ENG-20 same-value enable must not request a reset");
            Check(set_i32("gate.enable", gate ? 0 : 1) == AURADSP_OK,
                  "ENG-20 changed gate.enable accepted");
            Check((h->front_state_reset_req.load(std::memory_order_relaxed) &
                   kResetFrontGate) != 0,
                  "ENG-20 changed enable requests the gate reset");
            front_state_reset_rt(h);
            Check(set_i32("gate.enable", gate ? 0 : 1) == AURADSP_OK,
                  "ENG-20 repeat changed value accepted");
            Check(h->front_state_reset_req.load(std::memory_order_relaxed) == 0,
                  "ENG-20 repeated value must not re-request");

            int32_t mask = 0;
            Check(auradsp_get_param(h, "filter.channels", &mask, 4) == AURADSP_OK,
                  "ENG-20 read filter.channels");
            h->front_state_reset_req.store(0, std::memory_order_relaxed);
            Check(set_i32("filter.channels", mask) == AURADSP_OK,
                  "ENG-20 same-value mask accepted");
            Check(h->front_state_reset_req.load(std::memory_order_relaxed) == 0,
                  "ENG-20 same-value mask must not request a reset");
            Check(set_i32("filter.channels", mask ^ 0x0F) == AURADSP_OK,
                  "ENG-20 changed mask accepted");
            Check((h->front_state_reset_req.load(std::memory_order_relaxed) &
                   kResetFrontFilter) != 0,
                  "ENG-20 changed mask requests the filter reset");
            auradsp_destroy(h);
        }
    }

    /* ---- ENG-22：spatial_math 纯函数非有限输入设防 ---- */
    {
        Check(spat_clampf((float)NAN, -1.0f, 1.0f) == -1.0f,
              "ENG-22 clampf NaN maps to lower bound");
        Check(spat_clampf(INFINITY, 0.0f, 1.0f) == 1.0f,
              "ENG-22 clampf +Inf maps to upper bound");
        Check(spat_clampf(-INFINITY, 0.0f, 1.0f) == 0.0f,
              "ENG-22 clampf -Inf maps to lower bound");
        Check(spat_wrap_deg(INFINITY) == 0.0f, "ENG-22 wrap +Inf returns 0");
        Check(spat_wrap_deg(-INFINITY) == 0.0f, "ENG-22 wrap -Inf returns 0");
        Check(spat_wrap_deg((float)NAN) == 0.0f, "ENG-22 wrap NaN returns 0");
        Check(spat_wrap_deg(540.0f) == 180.0f, "ENG-22 wrap 540 -> 180");
        Check(spat_wrap_deg(-540.0f) == -180.0f, "ENG-22 wrap -540 -> -180");
        Check(spat_wrap_deg(190.0f) == -170.0f, "ENG-22 wrap 190 -> -170");
        Check(spat_wrap_deg(-190.0f) == 170.0f, "ENG-22 wrap -190 -> 170");
        const float big = spat_wrap_deg(1.0e20f);
        Check(std::isfinite(big) && big >= -180.0f && big <= 180.0f,
              "ENG-22 wrap folds huge finite values in range");
        for (float deg : {(float)INFINITY, -(float)INFINITY, (float)NAN}) {
            const float itd = spatial_itd_samples(deg, 48000.0f);
            Check(std::isfinite(itd) && itd >= 0.0f &&
                      itd <= (float)(auradsp_handle_s::kSpatItdLen - 1),
                  "ENG-22 itd_samples non-finite input stays in range");
        }
    }

    /* ---- ENG-26：front gate reset 一并清 gate_ag_* ---- */
    {
        auradsp_handle h = auradsp_create(48000.0f, 512);
        Check(h != nullptr, "create engine for ENG-26");
        if (h) {
            h->gate_ag_in = 0.3;
            h->gate_ag_out = 0.2;
            h->gate_ag_comp = 2.0;
            h->gate_ag_g_sm = 0.5f;
            h->front_state_reset_req.fetch_or(kResetFrontGate,
                                              std::memory_order_release);
            front_state_reset_rt(h);
            Check(h->gate_ag_in == 0.0 && h->gate_ag_out == 0.0 &&
                      h->gate_ag_comp == 1.0 && h->gate_ag_g_sm == 1.0f,
                  "ENG-26 front gate reset clears gate auto-gain state");
            auradsp_destroy(h);
        }
    }

    /* ---- ENG-27：shelf 块末有限性检查，NaN 不再粘住状态 ---- */
    {
        auradsp_handle h = auradsp_create(48000.0f, 512);
        Check(h != nullptr, "create engine for ENG-27");
        if (h) {
            int32_t on = 1;
            float gain = 6.0f;
            Check(auradsp_set_param(h, "shelf.enable", &on, 4) == AURADSP_OK,
                  "ENG-27 shelf.enable accepted");
            Check(auradsp_set_param(h, "shelf.gain", &gain, 4) == AURADSP_OK,
                  "ENG-27 shelf.gain accepted");
            float dirty[8] = {NAN, NAN, 0.25f, 0.25f, -0.1f, 0.1f, 0.0f, 0.0f};
            shelf_process(h, dirty, 4);
            Check(std::isfinite(h->shelf.z1[0]) && std::isfinite(h->shelf.z2[0]) &&
                      std::isfinite(h->shelf.z1[1]) && std::isfinite(h->shelf.z2[1]),
                  "ENG-27 NaN block does not poison shelf state");
            float clean[8] = {0.25f, 0.25f, -0.2f, 0.2f, 0.1f, -0.1f, 0.0f, 0.0f};
            shelf_process(h, clean, 4);
            bool finite_out = true;
            for (float v : clean) finite_out = finite_out && std::isfinite(v);
            Check(finite_out, "ENG-27 next block recovers with finite output");
            auradsp_destroy(h);
        }
    }

    /* ---- ENG-29：CompressorDisable 不再直写 RT 拥有的 GR 计量 ---- */
    {
        JamesDSPGlobalMemoryAllocation();
        auto h = std::make_unique<auradsp_handle_s>();
        if (JamesDSPInit(&h->jdsp, 64, 48000.0f) == 1) {
            h->jdsp.compEnabled = 1;
            h->jdsp.comp_gr = 2.5f;
            h->jdsp.comp_gr_band[0] = 1.25f;
            CompressorDisable(&h->jdsp);
            Check(h->jdsp.compEnabled == 0, "ENG-29 disable clears enabled");
            Check(h->jdsp.comp_gr == 2.5f && h->jdsp.comp_gr_band[0] == 1.25f,
                  "ENG-29 disable leaves RT-owned GR meters untouched");
            JamesDSPFree(&h->jdsp);
        } else {
            Check(false, "ENG-29 init legacy core");
        }
        JamesDSPGlobalMemoryDeallocation();
    }

    /* ---- L-4：CompressorCommit 拒 NaN，频段非有限字段回落宏参数 ---- */
    {
        JamesDSPGlobalMemoryAllocation();
        auto h = std::make_unique<auradsp_handle_s>();
        h->sample_rate = 48000.0f;
        if (JamesDSPInit(&h->jdsp, 64, 48000.0f) == 1) {
            const double freqs[7] = {95.0, 200.0, 400.0, 800.0, 1600.0, 3400.0, 7500.0};
            const double gains[7] = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
            FFTCompander* before = h->jdsp.compActive[0][0];
            const float before_thr = before->thresholdDb;
            Check(CompressorCommit(&h->jdsp, 0, 48000.0f, 1, 3, (float)NAN, 4.0f,
                                   0.0f, 1.0f, 0.14f, 0.14f, 0.0f, 0, nullptr, 0,
                                   freqs, gains, 1, 1) == -1,
                  "L-4 NaN threshold rejected");
            Check(h->jdsp.compActive[0][0] == before &&
                      h->jdsp.compActive[0][0]->thresholdDb == before_thr,
                  "L-4 rejected commit leaves the active snapshot untouched");
            Check(CompressorCommit(&h->jdsp, 0, 48000.0f, 1, 3, -18.0f, 4.0f, 0.0f,
                                   1.0f, 0.14f, 0.14f, (float)NAN, 0, nullptr, 0,
                                   freqs, gains, 1, 1) == -1,
                  "L-4 NaN sidechain HPF rejected");
            double nan_freqs[7] = {95.0, 200.0, 400.0, 800.0, 1600.0, 3400.0, 7500.0};
            nan_freqs[3] = (double)NAN;
            Check(CompressorCommit(&h->jdsp, 0, 48000.0f, 1, 3, -18.0f, 4.0f, 0.0f,
                                   1.0f, 0.14f, 0.14f, 0.0f, 0, nullptr, 0,
                                   nan_freqs, gains, 1, 1) == -1,
                  "L-4 NaN band frequency rejected");

            CompBandParams bands[7];
            for (int b = 0; b < 7; ++b) {
                bands[b].thresholdDb = -18.0f;
                bands[b].ratio = 4.0f;
                bands[b].kneeDb = 0.0f;
                bands[b].attackT = 0.14f;
                bands[b].releaseT = 0.14f;
                bands[b].enable = 1;
                bands[b].solo = 0;
                bands[b].mute = 0;
                bands[b].attackFac = 0.0f;
                bands[b].releaseFac = 0.0f;
            }
            bands[0].attackT = (float)NAN;
            bands[0].releaseT = (float)NAN;
            Check(CompressorCommit(&h->jdsp, 0, 48000.0f, 1, 3, -18.0f, 4.0f, 0.0f,
                                   1.0f, 0.05f, 0.07f, 0.0f, 0, bands, 0,
                                   freqs, gains, 1, 1) == 1,
                  "L-4 band NaN times fall back to macro params");
            if (h->jdsp.compActive[0][0]) {
                const CompBandParams& b0 = h->jdsp.compActive[0][0]->bands[0];
                Check(b0.attackT == 0.05f && b0.releaseT == 0.07f,
                      "L-4 band fallback uses the macro attack/release");
                Check(std::isfinite(b0.attackFac) && std::isfinite(b0.releaseFac),
                      "L-4 band time factors stay finite");
            }
            JamesDSPFree(&h->jdsp);
        } else {
            Check(false, "L-4 init legacy core");
        }
        JamesDSPGlobalMemoryDeallocation();
    }

    /* ---- L-5：测试门有界自旋（卡死自愈）+ 随实例复位 ---- */
    {
        JamesDSPGlobalMemoryAllocation();
        auto h = std::make_unique<auradsp_handle_s>();
        if (JamesDSPInit(&h->jdsp, 256, 48000.0f) == 1 &&
            JamesDSPRebuildChain(&h->jdsp, nullptr) == 0) {
            auraChainTestGate = 1;
            auraChainTestGateEntered = 0;
            const auto t0 = std::chrono::steady_clock::now();
            JamesDSPProcess(&h->jdsp, 256);
            const double elapsed_ms =
                std::chrono::duration<double, std::milli>(
                    std::chrono::steady_clock::now() - t0)
                    .count();
            Check(auraChainTestGate == 0,
                  "L-5 stuck chain test gate self-heals instead of spinning forever");
            Check(auraChainTestGateEntered == 0,
                  "L-5 gate entered flag cleared after bounded wait");
            Check(elapsed_ms < 15000.0,
                  "L-5 bounded spin finishes within a bounded time");
            /* 新实例初始化复位全局门（旧病：同进程重建引擎后残留门卡死新实例） */
            auraChainTestGate = 1;
            auraChainTestGateEntered = 1;
            auraEqTestGate = 1;
            auraEqTestGateEntered = 1;
            JamesDSPFree(&h->jdsp);
            Check(JamesDSPInit(&h->jdsp, 256, 48000.0f) == 1,
                  "L-5 re-init legacy core");
            Check(auraChainTestGate == 0 && auraChainTestGateEntered == 0,
                  "L-5 JamesDSPInit resets the chain test gate");
            Check(auraEqTestGate == 0 && auraEqTestGateEntered == 0,
                  "L-5 constructor resets the EQ test gate");
            JamesDSPFree(&h->jdsp);
        } else {
            Check(false, "L-5 init legacy core");
        }
        JamesDSPGlobalMemoryDeallocation();
    }
    return failures;
}

int main(int argc, char** argv) {
    const char* mode = (argc > 1) ? argv[1] : "liveprog";
    if (std::strcmp(mode, "reverb") == 0) failures += RunReverbBoundary();
    else if (std::strcmp(mode, "multimodal_eq") == 0) failures += RunMultimodalEqBoundary();
    else if (std::strcmp(mode, "pool_first_block") == 0) failures += RunPoolFirstBlock();
    else if (std::strcmp(mode, "limiter_deque") == 0) failures += RunLimiterDequeBoundary();
    else if (std::strcmp(mode, "gate_envelope") == 0) failures += RunGateBoundary();
    else if (std::strcmp(mode, "deesser_envelope") == 0) failures += RunDeesserBoundary();
    else if (std::strcmp(mode, "hrtf_staging_handshake") == 0) failures += RunHrtfStagingHandshake();
    else if (std::strcmp(mode, "harmonic_alignment") == 0) failures += RunHarmonicBoundary();
    else if (std::strcmp(mode, "tube_dc") == 0) failures += RunTubeDcBoundary();
    else if (std::strcmp(mode, "loudness_state") == 0) failures += RunLoudnessBoundary();
    else if (std::strcmp(mode, "spatial_geometry") == 0) { failures += RunChannelGuardBoundary(); failures += RunLatencyRateBoundary(); failures += RunProbeBoundary(); failures += RunEelRamBoundary(); failures += RunLiveProgSliderBoundary(); failures += RunSpatialBoundary(); failures += RunVizFftBoundary(); failures += RunAudioFileBoundary(); test_matrix_source_gate(); test_matrix_coeffs(); }
    else if (std::strcmp(mode, "reverb_state") == 0) failures += RunReverbStateBoundary();
    else if (std::strcmp(mode, "conv_alloc_fail") == 0) test_convolver_alloc_failure();
    else if (std::strcmp(mode, "compressor") == 0) {
        test_compressor();
        test_compressor_mb_96k();
        test_compressor_gr_units();
        test_compressor_commit_continuity();
        test_compressor_granularity_map();
    }
    else if (std::strcmp(mode, "compressor_commit_retry") == 0) test_compressor_commit_retry();
    else if (std::strcmp(mode, "batch_f_guards") == 0) failures += RunBatchFGuards();
    else if (std::strcmp(mode, "liveprog") == 0) {
        failures += RunLiveProgBoundary();
        failures += RunLiveProgCompileLockBoundary();
        failures += RunDestroyControlBoundary();
    }
    else {
        /* PLT-06: unknown mode must fail loudly, not silently run the
         * default case (a typo'd CTest mode name used to pass green). */
        std::fprintf(stderr, "unknown mode: %s\n", mode);
        return 2;
    }
    if (failures != 0) return 1;
    std::puts("dsp boundary safety: all checks passed");
    return 0;
}
