/* versioned_biquad.h — seqlock double-buffered biquad coefficients.
 *
 * PLT-05: extracted from engine_internal.h so biquad_snapshot_test
 * can include exactly what it tests. The test previously included
 * the whole handle header while its CMake target unconditionally
 * defined AURADSP_NO_PLUGINS — a BUILD-2-shaped trap: adding handle
 * usage or linking auradsp_core there would resurrect the handle
 * view mismatch (0xC0000005) with no visible warning. */
#pragma once

#include <atomic>
#include <cstdint>

struct BiquadCoefficients {
    double b0;
    double b1;
    double b2;
    double a1;
    double a2;
};

/* Versioned double buffering prevents RT from observing a mixed pole set. */
struct VersionedBiquad {
    struct Slot {
        std::atomic<double> b0{1.0}, b1{0.0}, b2{0.0}, a1{0.0}, a2{0.0};
    } slots[2];
    std::atomic<uint32_t> active{0};
    std::atomic<uint64_t> version{0};
    BiquadCoefficients rt{1.0, 0.0, 0.0, 0.0, 0.0};

    void publish(const BiquadCoefficients& next) noexcept {
        const uint32_t target = (active.load(std::memory_order_relaxed) ^ 1u) & 1u;
        const uint64_t current = version.load(std::memory_order_relaxed) & ~1ULL;
        version.store(current | 1u, std::memory_order_relaxed);
        /* Prevent slot stores from reordering before the odd seqlock state on weak-memory CPUs. */
        std::atomic_thread_fence(std::memory_order_seq_cst);
        Slot& slot = slots[target];
        slot.b0.store(next.b0, std::memory_order_relaxed);
        slot.b1.store(next.b1, std::memory_order_relaxed);
        slot.b2.store(next.b2, std::memory_order_relaxed);
        slot.a1.store(next.a1, std::memory_order_relaxed);
        slot.a2.store(next.a2, std::memory_order_relaxed);
        active.store(target, std::memory_order_release);
        version.store(current + 2u, std::memory_order_release);
    }

    BiquadCoefficients snapshot() noexcept {
        const uint64_t before = version.load(std::memory_order_acquire);
        if ((before & 1u) != 0)
            return rt;
        const uint32_t idx = active.load(std::memory_order_acquire) & 1u;
        const Slot& slot = slots[idx];
        const BiquadCoefficients next{
            slot.b0.load(std::memory_order_relaxed),
            slot.b1.load(std::memory_order_relaxed),
            slot.b2.load(std::memory_order_relaxed),
            slot.a1.load(std::memory_order_relaxed),
            slot.a2.load(std::memory_order_relaxed),
        };
        /* Order coefficient loads before the closing version check on weak-memory CPUs. */
        std::atomic_thread_fence(std::memory_order_acquire);
        const uint64_t after = version.load(std::memory_order_relaxed);
        if (after != before)
            return rt;
        rt = next;
        return next;
    }
};
