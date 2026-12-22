#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif

#include "legacy/cpthread.h"
#include "legacy/jdsp/jdsp_header.h"

/* P-090 / T9 test gate (defined in multimodalEQ.c; production 0). */
extern volatile long auraEqTestGate;
extern volatile long auraEqTestGateEntered;

static void FillAxis(double* freq, double* gain) {
    for (int i = 0; i < NUMPTS; ++i) {
        freq[i] = 20.0 * pow(1000.0, (double)i / (NUMPTS - 1));
        gain[i] = 0.0;
    }
}

static int RunFrozenUpdate(void) {
    JamesDSPGlobalMemoryAllocation();
    JamesDSPLib* jdsp = (JamesDSPLib*)calloc(1, sizeof(JamesDSPLib));
    if (!jdsp) return 1;
    const int rc = JamesDSPInit(jdsp, 256, 48000.0f);
    if (rc != 1) {
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    double freq[NUMPTS], gain[NUMPTS];
    FillAxis(freq, gain);
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 0, freq, gain);
    FFTConvolver2x2* first = jdsp->mEQ.activeConv;
    gain[7] = 3.0;
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 0, freq, gain);
    const int changed = jdsp->mEQ.activeConv != first;
    JamesDSPFree(jdsp);
    free(jdsp);
    JamesDSPGlobalMemoryDeallocation();
    if (!changed) {
        fprintf(stderr, "FAIL: frozen second EQ refresh was silently lost\n");
        return 1;
    }
    puts("multimodal EQ frozen updates: both committed");
    return 0;
}

static volatile long g_stop = 0;
static volatile long g_started = 0;
static volatile long g_failed = 0;

static long TestLoad(volatile long* value) {
#ifdef _WIN32
    return _InterlockedCompareExchange(value, 0, 0);
#else
    return __atomic_load_n(value, __ATOMIC_SEQ_CST);
#endif
}

static void TestStore(volatile long* value, long next) {
#ifdef _WIN32
    _InterlockedExchange(value, next);
#else
    __atomic_store_n(value, next, __ATOMIC_SEQ_CST);
#endif
}

static void* ProcessLoop(void* arg) {
    JamesDSPLib* jdsp = (JamesDSPLib*)arg;
    TestStore(&g_started, 1);
    while (!TestLoad(&g_stop)) {
        MultimodalEqualizerProcess(jdsp, 256);
        for (int i = 0; i < 256; ++i) {
            if (!isfinite(jdsp->tmpBuffer[0][i]) ||
                !isfinite(jdsp->tmpBuffer[1][i])) {
                TestStore(&g_stop, 1);
                TestStore(&g_failed, 1);
                break;
            }
        }
    }
    return NULL;
}

static int RunRefreshRace(void) {
    JamesDSPGlobalMemoryAllocation();
    JamesDSPLib* jdsp = (JamesDSPLib*)calloc(1, sizeof(JamesDSPLib));
    if (!jdsp) return 1;
    const int rc = JamesDSPInit(jdsp, 256, 48000.0f);
    if (rc != 1) {
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    double freq[NUMPTS], gain[NUMPTS];
    FillAxis(freq, gain);
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 0, freq, gain);
    MultimodalEqualizerEnable(jdsp, 1);
    memset(jdsp->tmpBuffer[0], 0, 256 * sizeof(float));
    memset(jdsp->tmpBuffer[1], 0, 256 * sizeof(float));
    TestStore(&g_stop, 0);
    TestStore(&g_started, 0);
    TestStore(&g_failed, 0);
    pthread_t thread;
    if (pthread_create(&thread, NULL, ProcessLoop, jdsp) != 0) {
        JamesDSPFree(jdsp);
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    while (!TestLoad(&g_started)) {
#ifdef _WIN32
        Sleep(0);
#else
        sched_yield();
#endif
    }
#ifdef _WIN32
    Sleep(1);
#else
    usleep(1000);
#endif
    for (int i = 0; i < 1000; ++i) {
        gain[7] = (i & 1) ? 3.0 : -3.0;
        jdsp->equalizerForceRefresh = 1;
        MultimodalEqualizerEnable(jdsp, 1);
    }
    TestStore(&g_stop, 1);
    pthread_join(thread, NULL);
    FFTConvolver2x2* beforeFinalRefresh = jdsp->mEQ.activeConv;
    jdsp->equalizerForceRefresh = 1;
    MultimodalEqualizerEnable(jdsp, 1);
    const int committed = jdsp->mEQ.activeConv != beforeFinalRefresh &&
                          jdsp->equalizerForceRefresh == 0;
    const int failed = TestLoad(&g_failed);
    JamesDSPFree(jdsp);
    free(jdsp);
    JamesDSPGlobalMemoryDeallocation();
    if (failed || !committed) {
        fprintf(stderr, "FAIL: EQ refresh race output=%s final-commit=%s\n",
                failed ? "non-finite" : "finite", committed ? "ok" : "lost");
        return 1;
    }
    puts("multimodal EQ refresh race: completed without invalid output");
    return 0;
}

/* R-C06: IIR path (operatingMode>0) coefficient tearing hammer.
 * The control thread republishes two opposite mild zigzag designs
 * while alternating operatingMode 1<->3 (so the section stride and
 * counts change too), while the process thread filters a bounded
 * live signal. A torn read mixes two designs' coefficients, strides
 * or section counts mid-block and can form unstable poles: output
 * must stay finite and bounded at all times, and the final
 * committed design must be the one audible afterwards. The iir_st
 * control case proves the same sequence is bounded when updates
 * land between blocks. */
static float g_iir_bound = 24.0f; /* mild soak bound; see RunIirRace */

static void* IirProcessLoop(void* arg) {
    JamesDSPLib* jdsp = (JamesDSPLib*)arg;
    TestStore(&g_started, 1);
    unsigned long ph = 0;
    while (!TestLoad(&g_stop)) {
        for (int i = 0; i < 256; ++i) {
            const double t = (double)(ph + (unsigned long)i) / 48000.0;
            const float v = (float)(0.6 * sin(6.283185307179586 * 997.0 * t) +
                                    0.3 * sin(6.283185307179586 * 331.0 * t));
            jdsp->tmpBuffer[0][i] = v;
            jdsp->tmpBuffer[1][i] = v;
        }
        ph += 256;
        MultimodalEqualizerProcess(jdsp, 256);
        for (int i = 0; i < 256; ++i) {
            const float a = jdsp->tmpBuffer[0][i];
            const float b = jdsp->tmpBuffer[1][i];
            if (!isfinite(a) || !isfinite(b) || fabsf(a) > g_iir_bound ||
                fabsf(b) > g_iir_bound) {
                TestStore(&g_stop, 1);
                TestStore(&g_failed, 1);
                break;
            }
        }
    }
    return NULL;
}

static double SteadyGainDb(JamesDSPLib* jdsp, double freqHz) {
    double acc = 0.0;
    long cnt = 0;
    for (int blk = 0; blk < 60; ++blk) {
        for (int i = 0; i < 256; ++i) {
            const double t = (double)(blk * 256 + i) / 48000.0;
            const float v = (float)(0.5 * sin(6.283185307179586 * freqHz * t));
            jdsp->tmpBuffer[0][i] = v;
            jdsp->tmpBuffer[1][i] = v;
        }
        MultimodalEqualizerProcess(jdsp, 256);
        if (blk >= 50) {
            for (int i = 0; i < 256; ++i) {
                acc += (double)jdsp->tmpBuffer[0][i] * jdsp->tmpBuffer[0][i];
                ++cnt;
            }
        }
    }
    const double rms = sqrt(acc / (double)cnt);
    return 20.0 * log10(rms / (0.5 / sqrt(2.0)));
}

static int RunIirRace(void) {
    JamesDSPGlobalMemoryAllocation();
    JamesDSPLib* jdsp = (JamesDSPLib*)calloc(1, sizeof(JamesDSPLib));
    if (!jdsp) return 1;
    const int rc = JamesDSPInit(jdsp, 256, 48000.0f);
    if (rc != 1) {
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    double freq[NUMPTS], gainA[NUMPTS], gainB[NUMPTS];
    FillAxis(freq, gainA);
    /* Mild zigzags (+/-3 dB points, +/-6 dB shelves), operatingMode
     * alternates 1<->3 so nSec/sec — the stride and loop bounds —
     * are in play; bound 24 is ~19x the single-thread control peak
     * (1.237). This is a soak, not a tearing discriminator: torn
     * mixtures of mild designs stay bounded, and with extreme
     * designs (+/-12 dB zigzags) the output magnitude under rapid
     * republishing is dominated by state-pumping transients of the
     * shared z1/z2 state (single-thread peaks 153 @ 4-block flips,
     * 4280 @ 1-block flips; pre- and post-fix races both reach
     * ~1e5..1e6, all finite) — no bound separates tearing from
     * legitimate switching transients there. The tearing guarantee
     * is therefore pinned by the source contract smoke
     * (smoke_iir_shadow_contract.py): control writes only the
     * inactive set, publish is a guarded atomic flip, RT loads the
     * active set once per block. */
    for (int i = 0; i < NUMPTS; ++i) {
        gainA[i] = (i & 1) ? -3.0 : 3.0;
        gainB[i] = -gainA[i];
    }
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 1, freq, gainA);
    MultimodalEqualizerEnable(jdsp, 1);
    TestStore(&g_stop, 0);
    TestStore(&g_started, 0);
    TestStore(&g_failed, 0);
    pthread_t thread;
    if (pthread_create(&thread, NULL, IirProcessLoop, jdsp) != 0) {
        JamesDSPFree(jdsp);
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    while (!TestLoad(&g_started)) {
#ifdef _WIN32
        Sleep(0);
#else
        sched_yield();
#endif
    }
    for (int i = 0; i < 20000 && !TestLoad(&g_failed); ++i)
        MultimodalEqualizerAxisInterpolation(jdsp, 0, (i & 1) ? 3 : 1,
                                             freq, (i & 1) ? gainB : gainA);
    TestStore(&g_stop, 1);
    pthread_join(thread, NULL);
    const int failed = TestLoad(&g_failed);
    /* Final commit must be audible: flat +12 dB then flat -12 dB. */
    double flat[NUMPTS];
    for (int i = 0; i < NUMPTS; ++i) flat[i] = 12.0;
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 2, freq, flat);
    const double gUp = SteadyGainDb(jdsp, 1000.0);
    for (int i = 0; i < NUMPTS; ++i) flat[i] = -12.0;
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 2, freq, flat);
    const double gDown = SteadyGainDb(jdsp, 1000.0);
    JamesDSPFree(jdsp);
    free(jdsp);
    JamesDSPGlobalMemoryDeallocation();
    if (failed) {
        fprintf(stderr, "FAIL: IIR coefficient race produced invalid output\n");
        return 1;
    }
    if (gUp < 9.0 || gDown > -9.0) {
        fprintf(stderr, "FAIL: IIR final commit not audible: +12 -> %.2f dB, "
                        "-12 -> %.2f dB\n", gUp, gDown);
        return 1;
    }
    puts("multimodal EQ IIR race: completed without invalid output");
    return 0;
}

/* T9/P-090 deterministic regression: hold the RT block after it has loaded
 * its IIR set, perform two rapid control updates, and prove the set the RT
 * is reading was not rewritten. With the old two-set design the second
 * update targeted 1-active == the in-flight retired set. */
static void* IirSetHoldProcess(void* arg) {
    JamesDSPLib* jdsp = (JamesDSPLib*)arg;
    MultimodalEqualizerProcess(jdsp, 256);
    return NULL;
}

static int RunIirSetRace(void) {
    JamesDSPGlobalMemoryAllocation();
    JamesDSPLib* jdsp = (JamesDSPLib*)calloc(1, sizeof(JamesDSPLib));
    if (!jdsp) return 1;
    const int rc = JamesDSPInit(jdsp, 256, 48000.0f);
    if (rc != 1) {
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    double freq[NUMPTS], gainA[NUMPTS], gainB[NUMPTS], gainC[NUMPTS];
    FillAxis(freq, gainA);
    for (int i = 0; i < NUMPTS; ++i) {
        gainB[i] = (i & 1) ? -6.0 : 6.0;
        gainC[i] = (i & 1) ? 9.0 : -9.0;
    }
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 1, freq, gainA);
    MultimodalEqualizerEnable(jdsp, 1);
    /* Warm procCount past the initial publish so the next control update
     * may publish while the RT block is in-flight. */
    for (int b = 0; b < 5; ++b) {
        for (int i = 0; i < 256; ++i) {
            jdsp->tmpBuffer[0][i] = 0.25f;
            jdsp->tmpBuffer[1][i] = 0.25f;
        }
        MultimodalEqualizerProcess(jdsp, 256);
    }

    auraEqTestGate = 1;
    auraEqTestGateEntered = 0;
    pthread_t thread;
    if (pthread_create(&thread, NULL, IirSetHoldProcess, jdsp) != 0) {
        auraEqTestGate = 0;
        JamesDSPFree(jdsp);
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    /* [RV18-ENG-34] 时间界等待（POSIX 计数 yield 非时间界、慢机误报）。 */
    int waited = 0;
    while (!auraEqTestGateEntered && waited < 4000) {
#ifdef _WIN32
        Sleep(1);
#else
        usleep(1000);
#endif
        ++waited;
    }
    if (!auraEqTestGateEntered) {
        auraEqTestGate = 0;
        pthread_join(thread, NULL);
        JamesDSPFree(jdsp);
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        fprintf(stderr, "FAIL: RT never entered the T9 set-hold gate\n");
        return 1;
    }

    const long rtSet = jdsp->mEQ.iirRtSet;
    const float *rc1 = rtSet == 0 ? jdsp->mEQ.c1
                      : rtSet == 1 ? jdsp->mEQ.c1S : jdsp->mEQ.c1T;
    const float *rc2 = rtSet == 0 ? jdsp->mEQ.c2
                      : rtSet == 1 ? jdsp->mEQ.c2S : jdsp->mEQ.c2T;
    const float *rd0 = rtSet == 0 ? jdsp->mEQ.d0
                      : rtSet == 1 ? jdsp->mEQ.d0S : jdsp->mEQ.d0T;
    const float *rd1 = rtSet == 0 ? jdsp->mEQ.d1
                      : rtSet == 1 ? jdsp->mEQ.d1S : jdsp->mEQ.d1T;
    const char *rsec = rtSet == 0 ? jdsp->mEQ.sec
                      : rtSet == 1 ? jdsp->mEQ.secS : jdsp->mEQ.secT;
    const int rnSec = rtSet == 0 ? jdsp->mEQ.nSec
                     : rtSet == 1 ? jdsp->mEQ.nSecS : jdsp->mEQ.nSecT;
    const float rGain = rtSet == 0 ? jdsp->mEQ.overallGain
                       : rtSet == 1 ? jdsp->mEQ.overallGainS
                                    : jdsp->mEQ.overallGainT;
    float c1[(NUMPTS - 1) * MAXSECTIONS], c2[(NUMPTS - 1) * MAXSECTIONS];
    float d0[(NUMPTS - 1) * MAXSECTIONS], d1[(NUMPTS - 1) * MAXSECTIONS];
    char sec[NUMPTS - 1];
    memcpy(c1, rc1, sizeof(c1));
    memcpy(c2, rc2, sizeof(c2));
    memcpy(d0, rd0, sizeof(d0));
    memcpy(d1, rd1, sizeof(d1));
    memcpy(sec, rsec, sizeof(sec));

    /* Two rapid updates while the RT is still inside the old set. */
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 1, freq, gainB);
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 3, freq, gainC);

    const int changed =
        memcmp(c1, rc1, sizeof(c1)) != 0 ||
        memcmp(c2, rc2, sizeof(c2)) != 0 ||
        memcmp(d0, rd0, sizeof(d0)) != 0 ||
        memcmp(d1, rd1, sizeof(d1)) != 0 ||
        memcmp(sec, rsec, sizeof(sec)) != 0 ||
        rnSec != (rtSet == 0 ? jdsp->mEQ.nSec
                 : rtSet == 1 ? jdsp->mEQ.nSecS : jdsp->mEQ.nSecT) ||
        rGain != (rtSet == 0 ? jdsp->mEQ.overallGain
                  : rtSet == 1 ? jdsp->mEQ.overallGainS : jdsp->mEQ.overallGainT);

    auraEqTestGate = 0;
    pthread_join(thread, NULL);
    /* [RV18-ENG-34] 采纳断言：下一块 RT 载入的集须为最后发布的
     * active 集（gainC），不只证在途集未改写。 */
    for (int i = 0; i < 256; ++i) {
        jdsp->tmpBuffer[0][i] = 0.25f;
        jdsp->tmpBuffer[1][i] = 0.25f;
    }
    MultimodalEqualizerProcess(jdsp, 256);
    const int adopted = jdsp->mEQ.iirRtSet == jdsp->mEQ.iirActive &&
                        jdsp->mEQ.iirRtSet != rtSet;
    JamesDSPFree(jdsp);
    free(jdsp);
    JamesDSPGlobalMemoryDeallocation();
    if (changed) {
        fprintf(stderr, "FAIL: control rewrote RT in-flight IIR set %ld\n", rtSet);
        return 1;
    }
    if (!adopted) {
        fprintf(stderr, "FAIL: RT did not adopt last published IIR set\n");
        return 1;
    }
    printf("multimodal EQ IIR triple-set: RT set %ld untouched across two rapid updates\n",
           rtSet);
    return 0;
}

/* Control case for race_iir: identical zigzag designs and signal,
 * but updates land strictly between blocks on one thread (the
 * strongest semantics any publish discipline can guarantee). If
 * this explodes, the designs themselves are unstable and the
 * hammer bound/design must be softened; if it stays bounded, the
 * race failure is genuinely tearing. */
static int RunIirSingleThread(void) {
    JamesDSPGlobalMemoryAllocation();
    JamesDSPLib* jdsp = (JamesDSPLib*)calloc(1, sizeof(JamesDSPLib));
    if (!jdsp) return 1;
    const int rc = JamesDSPInit(jdsp, 256, 48000.0f);
    if (rc != 1) {
        free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    double freq[NUMPTS], gainA[NUMPTS], gainB[NUMPTS];
    FillAxis(freq, gainA);
    for (int i = 0; i < NUMPTS; ++i) {
        gainA[i] = (i & 1) ? -3.0 : 3.0;
        gainB[i] = -gainA[i];
    }
    MultimodalEqualizerAxisInterpolation(jdsp, 0, 1, freq, gainA);
    MultimodalEqualizerEnable(jdsp, 1);
    unsigned long ph = 0;
    int bad = 0;
    float peak = 0.0f;
    for (int it = 0; it < 4000 && !bad; ++it) {
        MultimodalEqualizerAxisInterpolation(jdsp, 0, (it & 1) ? 3 : 1,
                                             freq, (it & 1) ? gainB : gainA);
        for (int blk = 0; blk < 4 && !bad; ++blk) {
            for (int i = 0; i < 256; ++i) {
                const double t = (double)(ph + (unsigned long)i) / 48000.0;
                const float v = (float)(0.6 * sin(6.283185307179586 * 997.0 * t) +
                                        0.3 * sin(6.283185307179586 * 331.0 * t));
                jdsp->tmpBuffer[0][i] = v;
                jdsp->tmpBuffer[1][i] = v;
            }
            ph += 256;
            MultimodalEqualizerProcess(jdsp, 256);
            for (int i = 0; i < 256; ++i) {
                const float a = jdsp->tmpBuffer[0][i];
                if (!isfinite(a)) bad = 1;
                else if (fabsf(a) > peak) peak = fabsf(a);
                if (peak > 24.0f) bad = 1;
            }
        }
    }
    JamesDSPFree(jdsp);
    free(jdsp);
    JamesDSPGlobalMemoryDeallocation();
    if (bad) {
        fprintf(stderr, "FAIL: IIR zigzag designs unstable even "
                        "single-threaded (peak %.3f)\n", (double)peak);
        return 1;
    }
    printf("multimodal EQ IIR single-thread control: bounded "
           "(peak %.3f)\n", (double)peak);
    return 0;
}

int main(int argc, char** argv) {
    const char* mode = (argc > 1) ? argv[1] : "frozen";
    if (strcmp(mode, "race") == 0) return RunRefreshRace();
    if (strcmp(mode, "race_iir") == 0) return RunIirRace();
    if (strcmp(mode, "race_iir_set") == 0) return RunIirSetRace();
    if (strcmp(mode, "iir_st") == 0) return RunIirSingleThread();
    if (strcmp(mode, "frozen") == 0) return RunFrozenUpdate();
    /* PLT-06: unknown mode must not silently run the default case. */
    fprintf(stderr, "unknown mode: %s\n", mode);
    return 2;
}
