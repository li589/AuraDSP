/* T10/P-091 deterministic regression: hold the RT block after it loaded its
 * chain set, then perform two rapid graph.order rebuilds and prove the set
 * the RT is reading was not rewritten. */
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <chrono>
#include <thread>

extern "C" {
#include "legacy/jdsp/jdsp_header.h"
}

extern "C" void JamesDSPProcess(JamesDSPLib* jdsp, size_t n);
extern "C" volatile long auraChainTestGate;
extern "C" volatile long auraChainTestGateEntered;

namespace {

const char* kOrderA =
    "tube,comp,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output";
const char* kOrderB =
    "output,reverb,stereo,crossfeed,liveprog,ddc,convolver,arbmag,eq,bass,comp,tube";

}  // namespace

int main() {
    JamesDSPGlobalMemoryAllocation();
    JamesDSPLib* jdsp = (JamesDSPLib*)std::calloc(1, sizeof(JamesDSPLib));
    if (!jdsp) return 1;
    if (JamesDSPInit(jdsp, 256, 48000.0f) != 1) {
        std::free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }
    if (JamesDSPRebuildChain(jdsp, nullptr) != 0) {
        std::fprintf(stderr, "FAIL: default chain rebuild\n");
        JamesDSPFree(jdsp);
        std::free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }

    auraChainTestGate = 1;
    auraChainTestGateEntered = 0;
    std::thread rt([jdsp] { JamesDSPProcess(jdsp, 256); });
    for (int i = 0; i < 2000 && !auraChainTestGateEntered; ++i)
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    if (!auraChainTestGateEntered) {
        auraChainTestGate = 0;
        rt.join();
        std::fprintf(stderr, "FAIL: RT never entered the chain-set gate\n");
        JamesDSPFree(jdsp);
        std::free(jdsp);
        JamesDSPGlobalMemoryDeallocation();
        return 1;
    }

    const long set = jdsp->chainRtSet;
    unsigned int order[16];
    std::memcpy(order, jdsp->chainOrder[set], sizeof(order));
    const int len = jdsp->chainLen[set];

    /* Two rapid rebuilds while the RT block still reads `set`. */
    const int r1 = JamesDSPRebuildChain(jdsp, kOrderA);
    const int r2 = JamesDSPRebuildChain(jdsp, kOrderB);

    const bool changed =
        std::memcmp(order, jdsp->chainOrder[set], sizeof(order)) != 0 ||
        len != jdsp->chainLen[set];

    auraChainTestGate = 0;
    rt.join();
    JamesDSPFree(jdsp);
    std::free(jdsp);
    JamesDSPGlobalMemoryDeallocation();

    if (r1 != 0 || r2 != 0) {
        std::fprintf(stderr, "FAIL: valid reorder rejected r1=%d r2=%d\n", r1, r2);
        return 1;
    }
    if (changed) {
        std::fprintf(stderr, "FAIL: rebuild rewrote RT in-flight chain set %ld\n", set);
        return 1;
    }
    std::printf("chain order atomic: RT set %ld untouched across two rapid rebuilds\n", set);
    return 0;
}
