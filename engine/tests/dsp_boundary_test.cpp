#include "engine_internal.h"
#include "dsp/dsp_mc_liveprog.h"
#include "legacy/jdsp/jdsp_header.h"

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>

extern "C" void VTInit(VacuumTube* tube, double fs);
extern "C" void VTProcess(VacuumTube* tube, float* left, float* right,
                          float* outLeft, float* outRight, size_t frames);

namespace {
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
    h->p.deesser_enable.store(1, std::memory_order_relaxed);
    h->p.deesser_freq.store(6000.0f, std::memory_order_relaxed);
    h->p.deesser_amount.store(1.0f, std::memory_order_relaxed);
    h->p.gate_autogain.store(0, std::memory_order_relaxed);
    float io[2] = {1.0f, 1.0f};
    gate_process(h.get(), io, 1);
    Check(h->gate_ds_env[0] > 0.0f && h->gate_ds_env[0] < 0.02f,
          "stereo deesser must use the 2ms smoothing increment");

    auto mc = std::make_unique<auradsp_handle_s>();
    mc->sample_rate = 48000.0f;
    mc->p.gate_threshold.store(-60.0f, std::memory_order_relaxed);
    mc->p.gate_attack.store(1.0f, std::memory_order_relaxed);
    mc->p.gate_release.store(10.0f, std::memory_order_relaxed);
    mc->p.gate_range.store(0.0f, std::memory_order_relaxed);
    mc->p.gate_hold_ms.store(0.0f, std::memory_order_relaxed);
    mc->p.gate_channels.store(0x03, std::memory_order_relaxed);
    mc->p.deesser_enable.store(1, std::memory_order_relaxed);
    mc->p.deesser_freq.store(6000.0f, std::memory_order_relaxed);
    mc->p.deesser_amount.store(1.0f, std::memory_order_relaxed);
    mc->p.gate_autogain.store(0, std::memory_order_relaxed);
    float mcIo[2] = {1.0f, 1.0f};
    gate_process_mc(mc.get(), mcIo, 1, 2);
    Check(mc->gate_ds_env[0] > 0.0f && mc->gate_ds_env[0] < 0.02f,
          "MC deesser must use the 2ms smoothing increment");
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

int RunSpatialBoundary() {
    const float front = spatial_itd_samples(179.999f, 48000.0f);
    const float rear = spatial_itd_samples(-179.999f, 48000.0f);
    Check(std::fabs(front - rear) < 0.05f,
          "ITD must remain continuous across the +/-180 degree wrap");
    Check(spatial_itd_samples(180.0f, 48000.0f) < 0.05f &&
          std::fabs(spatial_itd_samples(120.0f, 48000.0f) -
                    spatial_itd_samples(60.0f, 48000.0f)) < 0.01f,
          "rear-hemisphere ITD must fold around 90 degrees");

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
    Check(rearRatio < frontRatio * 0.8f,
          "6.1 back-center must use rear pinna geometry");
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
}

int main(int argc, char** argv) {
    const char* mode = (argc > 1) ? argv[1] : "liveprog";
    if (std::strcmp(mode, "reverb") == 0) failures += RunReverbBoundary();
    else if (std::strcmp(mode, "multimodal_eq") == 0) failures += RunMultimodalEqBoundary();
    else if (std::strcmp(mode, "pool_first_block") == 0) failures += RunPoolFirstBlock();
    else if (std::strcmp(mode, "limiter_deque") == 0) failures += RunLimiterDequeBoundary();
    else if (std::strcmp(mode, "gate_envelope") == 0) failures += RunGateBoundary();
    else if (std::strcmp(mode, "harmonic_alignment") == 0) failures += RunHarmonicBoundary();
    else if (std::strcmp(mode, "tube_dc") == 0) failures += RunTubeDcBoundary();
    else if (std::strcmp(mode, "loudness_state") == 0) failures += RunLoudnessBoundary();
    else if (std::strcmp(mode, "spatial_geometry") == 0) failures += RunSpatialBoundary();
    else failures += RunLiveProgBoundary();
    if (failures != 0) return 1;
    std::puts("dsp boundary safety: all checks passed");
    return 0;
}
