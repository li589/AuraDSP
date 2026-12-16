#include "auradsp_engine.h"

#include <cstdint>
#include <cstdio>

int main() {
    uint32_t samples = 0;
    const int rc = auradsp_probe_component_topology(
        "comp", nullptr, 0.0, 96000.0, 8, 1, 0, &samples);
    if (rc != 0 || samples == 0) {
        std::fprintf(stderr, "FAIL: MC topology probe rc=%d samples=%u\n", rc, samples);
        return 1;
    }
    std::printf("MC topology probe: %u samples\n", samples);

    /* 复核（2026-12-17）：eq/liveprog 探针只接受 8000..192000（与
     * JamesDSPInit 真实范围一致）。>192k 必须在入口拒绝，不得进入会在
     * NULL freqData 上写入的 AxisInterpolation。此前允许到 384k。 */
    float eq_out[2] = {0.0f, 0.0f};
    const int rc_eq = auradsp_probe_eq_response(
        384000, "20:0;1000:0;20000:0", 2, 20000.0, eq_out);
    if (rc_eq != AURADSP_E_PARAM) {
        std::fprintf(stderr, "FAIL: eq probe accepted 384k (rc=%d)\n", rc_eq);
        return 1;
    }
    const int rc_lp = auradsp_probe_liveprog_response(
        384000, "out1 = in1", nullptr, 0, 0, 0, 2, 20000.0, eq_out);
    if (rc_lp != AURADSP_E_PARAM) {
        std::fprintf(stderr, "FAIL: liveprog probe accepted 384k (rc=%d)\n", rc_lp);
        return 1;
    }
    std::printf("probe samplerate guards: 384k rejected\n");
    return 0;
}
