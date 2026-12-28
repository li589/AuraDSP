// plugin_transport_clock_test.cpp — PLG-77 传输时间轴诚实口径单测。
//
// 断言三格式 flags 只声明自由运行宿主能诚实提供的事实，且 VST2
// samplePos/nanoSeconds、CLAP steady_time/song_pos_seconds 随块推进。
#include "plugins/formats/transport_clock.h"

#include <cstdio>

namespace {

int g_fail = 0;

void Check(const char* name, bool ok) {
    std::printf("[%s] %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++g_fail;
}

}  // namespace

int main() {
    using namespace auradsp::transport;

    Check("VST3 flags keep playing/cont/system/tempo/timesig",
          (kVst3Flags & kVst3Playing) != 0 &&
              (kVst3Flags & kVst3ContTimeValid) != 0 &&
              (kVst3Flags & kVst3SystemTimeValid) != 0 &&
              (kVst3Flags & kVst3TempoValid) != 0 &&
              (kVst3Flags & kVst3TimeSigValid) != 0);
    Check("VST3 flags drop music/bar/cycle",
          (kVst3Flags & kVst3ProjectTimeMusicValid) == 0 &&
              (kVst3Flags & kVst3BarPositionValid) == 0 &&
              (kVst3Flags & kVst3CycleValid) == 0);

    Check("VST2 flags keep playing/nanos/tempo/timesig",
          (kVst2Flags & kVst2TransportPlaying) != 0 &&
              (kVst2Flags & kVst2NanosValid) != 0 &&
              (kVst2Flags & kVst2TempoValid) != 0 &&
              (kVst2Flags & kVst2TimeSigValid) != 0);
    Check("VST2 flags drop ppq/bars",
          (kVst2Flags & kVst2PpqPosValid) == 0 &&
              (kVst2Flags & kVst2BarsValid) == 0);

    Check("CLAP flags keep playing/tempo/timesig/seconds",
          (kClapFlags & kClapIsPlaying) != 0 &&
              (kClapFlags & kClapHasTempo) != 0 &&
              (kClapFlags & kClapHasTimeSignature) != 0 &&
              (kClapFlags & kClapHasSecondsTimeline) != 0);
    Check("CLAP flags drop beats timeline",
          (kClapFlags & kClapHasBeatsTimeline) == 0);

    // VST2 连续采样推进：0 → 256 → 512，秒轴同步推进。
    int64_t samples = 0;
    Check("VST2 samplePos starts at 0", Vst2SamplePos(samples) == 0.0);
    samples += 256;
    Check("VST2 samplePos advances by block",
          Vst2SamplePos(samples) == 256.0);
    samples += 256;
    Check("VST2 samplePos advances again", Vst2SamplePos(samples) == 512.0);
    Check("VST2 nanoSeconds advances with samplePos",
          Vst2NanoSeconds(48000, 48000.0) == 1e9 &&
              Vst2NanoSeconds(96000, 48000.0) == 2e9);

    // CLAP 秒轴为 1<<31 定点；steady_time 为采样计数。
    Check("CLAP steady_time advances by block",
          SteadyTime(0) == 0 && SteadyTime(256) == 256 &&
              SteadyTime(512) == 512);
    Check("CLAP song_pos_seconds fixed point",
          ClapSecondsFromSamples(48000, 48000.0) == (1LL << 31) &&
              ClapSecondsFromSamples(24000, 48000.0) == (1LL << 30));

    std::printf("plugin_transport_clock_test: %s (%d failures)\n",
                g_fail == 0 ? "PASS" : "FAIL", g_fail);
    return g_fail == 0 ? 0 : 1;
}
