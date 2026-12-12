#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stddef.h>
#include <math.h>
#include <time.h>
#include <float.h>
#ifdef _WIN32
#include <windows.h>
#else
#include <sched.h>
#include <unistd.h>
#endif
#include "legacy/cpthread.h"
#include "legacy/jdsp/Effects/eel2/dr_flac.h"
#include "legacy/jdsp/Effects/eel2/ns-eel.h"
#include "legacy/jdsp/jdsp_header.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int check_recursive_mutex(void)
{
    pthread_mutex_t mutex;
    if (aura_mutex_init_recursive(&mutex) != 0) return 1;
    if (pthread_mutex_lock(&mutex) != 0) return 2;
    if (pthread_mutex_lock(&mutex) != 0) return 3;
    if (pthread_mutex_unlock(&mutex) != 0) return 4;
    if (pthread_mutex_unlock(&mutex) != 0) return 5;
    if (pthread_mutex_destroy(&mutex) != 0) return 6;
    return 0;
}

static int check_sample_rate_and_free(void)
{
    JamesDSPLib *lib = (JamesDSPLib *)calloc(1, sizeof(JamesDSPLib));
    if (!lib) return 9;
    JamesDSPGlobalMemoryAllocation();
    if (!JamesDSPInit(lib, 256, 48000.0f))
    {
        free(lib);
        JamesDSPGlobalMemoryDeallocation();
        return 10;
    }
    JamesDSPSetSampleRate(lib, 44100.0f, 1);
    JamesDSPFree(lib);
    free(lib);
    JamesDSPGlobalMemoryDeallocation();
    return 0;
}

static volatile long g_blockEntered;
static volatile long g_blockRelease;
static volatile long g_blockStable;
static float *g_blockObserved;

static long BlockLoad(volatile long *value) {
#ifdef _WIN32
    return _InterlockedCompareExchange(value, 0, 0);
#else
    return __atomic_load_n(value, __ATOMIC_SEQ_CST);
#endif
}

static void BlockStore(volatile long *value, long next) {
#ifdef _WIN32
    _InterlockedExchange(value, next);
#else
    __atomic_store_n(value, next, __ATOMIC_SEQ_CST);
#endif
}

static void BlockingBlockProcess(dspsys *raw, size_t n) {
    (void)n;
    JamesDSPLib *lib = (JamesDSPLib *)raw;
    g_blockObserved = lib->tmpBuffer[0];
    BlockStore(&g_blockEntered, 1);
    while (!BlockLoad(&g_blockRelease)) {
#ifdef _WIN32
        Sleep(0);
#else
        sched_yield();
#endif
    }
    BlockStore(&g_blockStable, lib->tmpBuffer[0] == g_blockObserved);
}

typedef struct {
    JamesDSPLib *lib;
    float *left;
    float *right;
    float *outLeft;
    float *outRight;
} BlockProcessArgs;

typedef struct {
    JamesDSPLib *lib;
    int changeRate;
    long result;
    volatile long finished;
} BlockControlArgs;

static void *BlockSwapProcess(void *raw) {
    BlockProcessArgs *args = (BlockProcessArgs *)raw;
    args->lib->processFloatDeinterleaved(args->lib, args->left, args->right,
                                         args->outLeft, args->outRight, 64);
    return NULL;
}

static void *BlockSwapControl(void *raw) {
    BlockControlArgs *args = (BlockControlArgs *)raw;
    if (args->changeRate)
        JamesDSPSetSampleRate(args->lib, 44100.0f, 0);
    else
        args->result = JamesDSPReallocateBlock(args->lib, 128);
    BlockStore(&args->finished, 1);
    return NULL;
}

static int WaitBlockFlag(volatile long *flag, int iterations) {
    for (int i = 0; i < iterations && !BlockLoad(flag); ++i) {
#ifdef _WIN32
        Sleep(1);
#else
        usleep(1000);
#endif
    }
    return BlockLoad(flag) != 0;
}

static int check_block_swap(int changeRate)
{
    JamesDSPLib *lib = (JamesDSPLib *)calloc(1, sizeof(JamesDSPLib));
    if (!lib) return 9;
    JamesDSPGlobalMemoryAllocation();
    if (!JamesDSPInit(lib, 256, 48000.0f))
    {
        free(lib);
        JamesDSPGlobalMemoryDeallocation();
        return 10;
    }
    lib->processInternal = BlockingBlockProcess;
    g_blockObserved = NULL;
    BlockStore(&g_blockEntered, 0);
    BlockStore(&g_blockRelease, 0);
    BlockStore(&g_blockStable, 0);
    float left[64] = {0};
    float right[64] = {0};
    float outLeft[64] = {0};
    float outRight[64] = {0};
    float rejectedLeft[64];
    float rejectedRight[64];
    BlockProcessArgs processArgs = {lib, left, right, outLeft, outRight};
    BlockControlArgs controlArgs = {lib, changeRate, 0, 0};
    pthread_t processor;
    pthread_t control;
    int processorCreated = 0;
    int controlCreated = 0;
    int rc = 0;
    int completedEarly = 0;
    int stableBeforeRelease = 0;
    int rejectedZero = 0;
    int inflightDuringReject = 0;
    if (pthread_create(&processor, NULL, BlockSwapProcess, &processArgs) != 0)
    {
        rc = 11;
        goto cleanup;
    }
    processorCreated = 1;
    if (!WaitBlockFlag(&g_blockEntered, 1000))
    {
        rc = 12;
        goto cleanup;
    }
    if (pthread_create(&control, NULL, BlockSwapControl, &controlArgs) != 0)
    {
        rc = 13;
        goto cleanup;
    }
    controlCreated = 1;
    if (!WaitBlockFlag(&lib->rtBlockSwapPending, 500))
    {
        rc = 14;
        goto cleanup;
    }
    completedEarly = BlockLoad(&controlArgs.finished);
    stableBeforeRelease = lib->tmpBuffer[0] == g_blockObserved;
    for (int i = 0; i < 64; ++i)
    {
        rejectedLeft[i] = 42.0f;
        rejectedRight[i] = 42.0f;
    }
    lib->processFloatDeinterleaved(lib, left, right, rejectedLeft, rejectedRight, 64);
    rejectedZero = 1;
    for (int i = 0; i < 64; ++i)
        if (rejectedLeft[i] != 0.0f || rejectedRight[i] != 0.0f)
            rejectedZero = 0;
    inflightDuringReject = BlockLoad(&lib->rtBlockInFlight) == 1;

cleanup:
    BlockStore(&g_blockRelease, 1);
    if (processorCreated) pthread_join(processor, NULL);
    if (controlCreated) pthread_join(control, NULL);
    const int stableAfterRelease = BlockLoad(&g_blockStable);
    const int inflightAfter = BlockLoad(&lib->rtBlockInFlight);
    const int resized = changeRate ? lib->trueSampleRate == 44100.0f
                                   : lib->blockSizeMax == 128;
    if (rc != 0)
    {
        fprintf(stderr, "legacy block swap setup failed: %d\n", rc);
        free(lib);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    if (completedEarly || !stableBeforeRelease || !stableAfterRelease || !resized ||
        inflightAfter || !rejectedZero || !inflightDuringReject ||
        (!changeRate && !controlArgs.result)) {
        fprintf(stderr, "FAIL: block storage swap gate violated (early=%d before=%d after=%d resized=%d inflight=%d rejectZero=%d rejectInFlight=%d rc=%ld rate=%d)\n",
                completedEarly, stableBeforeRelease, stableAfterRelease, resized,
                inflightAfter, rejectedZero, inflightDuringReject,
                controlArgs.result, changeRate);
        free(lib);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    JamesDSPFree(lib);
    free(lib);
    JamesDSPGlobalMemoryDeallocation();
    printf("legacy block swap %s: old storage retired after RT exit\n",
           changeRate ? "sample-rate" : "reallocate");
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 2) return 2;
    int rc;
    if (strcmp(argv[1], "recursive") == 0)
        rc = check_recursive_mutex();
    else if (strcmp(argv[1], "block_swap") == 0)
        rc = check_block_swap(0);
    else if (strcmp(argv[1], "rate_swap") == 0)
        rc = check_block_swap(1);
    else if (strcmp(argv[1], "sample_rate") == 0)
        rc = check_sample_rate_and_free();
    else {
        /* PLT-06: unknown mode must not silently run the default case. */
        fprintf(stderr, "unknown mode: %s\n", argv[1]);
        return 2;
    }
    if (rc != 0)
    {
        fprintf(stderr, "legacy mutex case failed: %d\n", rc);
        return 1;
    }
    printf("legacy mutex %s: passed\n", argv[1]);
    return 0;
}
