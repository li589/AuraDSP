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

    /* 缺口#19（2026-12-20）：只证明「在途集没被改写」不够——重建的目的正是
     * 让新顺序生效。join 之后补两段：
     *   (a) 采纳：活动集已切到新集、内容 == 最后一次重建的顺序；再跑一块后
     *       RT 实际载入的集就是它（chainRtSet == chainActive）。
     *   (b) 拒绝：未知 id / 重复 id / 缺 stage / 空 order 必须返回 -1，且活动集
     *       及其内容原样不动（拒绝不得发布半成品）。
     * stage 下标与 jdspController.c 的 kAuraStages 表序一致（该表是文件内
     * static，测试拿不到，只能在此钉一份镜像）。 */
    static const unsigned int kOrderBIdx[12] = {11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0};
    const long active = jdsp->chainActive;
    const int active_in_range = active >= 0 && active <= 2;
    const int active_len = active_in_range ? jdsp->chainLen[active] : -1;
    const bool active_holds_b =
        active_in_range && active_len == 12 &&
        std::memcmp(jdsp->chainOrder[active], kOrderBIdx, sizeof(kOrderBIdx)) == 0;
    const bool published = active_holds_b && active != set;
    long rt_after = -1;
    if (published) {
        JamesDSPProcess(jdsp, 256);   /* gate 已清：不等待 */
        rt_after = jdsp->chainRtSet;
    }
    const bool adopted = published && rt_after == active;

    bool rejected = adopted;
    const char *bad[] = {
        /* 未知 id */
        "tube,bogus,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output",
        /* 重复 id */
        "tube,tube,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output",
        /* 缺 stage */
        "tube,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output",
        /* 空 order */
        "",
    };
    for (const char *ids : bad) {
        if (!rejected) break;
        const int r = JamesDSPRebuildChain(jdsp, ids);
        const bool same = jdsp->chainActive == active && jdsp->chainLen[active] == 12 &&
                          std::memcmp(jdsp->chainOrder[active], kOrderBIdx, sizeof(kOrderBIdx)) == 0;
        if (r != -1 || !same) {
            std::fprintf(stderr, "FAIL: invalid order not rejected cleanly r=%d ids=\"%s\" same=%d\n",
                         r, ids, (int)same);
            rejected = false;
        }
    }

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
    if (!published) {
        std::fprintf(stderr,
                     "FAIL: rebuild did not publish the latest order (in-flight set %ld, active %ld, len %d)\n",
                     set, active, active_len);
        return 1;
    }
    if (!adopted) {
        std::fprintf(stderr, "FAIL: next RT block did not adopt the published set (active %ld, rt %ld)\n",
                     active, rt_after);
        return 1;
    }
    if (!rejected) return 1;
    std::printf("chain order atomic: RT set %ld untouched across two rapid rebuilds; set %ld published and adopted; 4 invalid orders rejected\n",
                set, active);
    return 0;
}
