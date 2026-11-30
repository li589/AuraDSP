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
    return 0;
}
