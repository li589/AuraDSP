// transport_clock.h — 插件传输时间轴的诚实口径（PLG-77，2026-12-28）。
//
// 自由运行宿主没有音乐位置/小节/循环信息，只能诚实提供：
//   - 播放态（固定 playing）；
//   - 连续采样时间轴（从 0 单调递增，按块推进）；
//   - 秒时间轴（由采样数 / 采样率换算）；
//   - 固定 120 BPM / 4-4 拍号事实。
// 三格式的 flags 与换算集中在此，实例层只填字段；单测
// plugin_transport_clock_test 断言 flags 与推进值。
#pragma once

#include <cstdint>

namespace auradsp::transport {

// ---- VST3 ProcessContext flags（Steinberg::Vst::ProcessContext）----
inline constexpr uint32_t kVst3Playing = 1u << 1;
inline constexpr uint32_t kVst3SystemTimeValid = 1u << 8;
inline constexpr uint32_t kVst3ProjectTimeMusicValid = 1u << 9;
inline constexpr uint32_t kVst3TempoValid = 1u << 10;
inline constexpr uint32_t kVst3BarPositionValid = 1u << 11;
inline constexpr uint32_t kVst3CycleValid = 1u << 12;
inline constexpr uint32_t kVst3TimeSigValid = 1u << 13;
inline constexpr uint32_t kVst3ContTimeValid = 1u << 17;
inline constexpr uint32_t kVst3Flags =
    kVst3Playing | kVst3SystemTimeValid | kVst3TempoValid |
    kVst3TimeSigValid | kVst3ContTimeValid;

// ---- VST2 VstTimeInfo flags ----
inline constexpr int32_t kVst2TransportPlaying = 1 << 1;
inline constexpr int32_t kVst2NanosValid = 1 << 8;
inline constexpr int32_t kVst2PpqPosValid = 1 << 9;
inline constexpr int32_t kVst2TempoValid = 1 << 10;
inline constexpr int32_t kVst2BarsValid = 1 << 11;
inline constexpr int32_t kVst2TimeSigValid = 1 << 13;
inline constexpr int32_t kVst2Flags =
    kVst2TransportPlaying | kVst2NanosValid | kVst2TempoValid |
    kVst2TimeSigValid;

// ---- CLAP transport flags ----
inline constexpr uint32_t kClapHasTempo = 1u << 0;
inline constexpr uint32_t kClapHasBeatsTimeline = 1u << 1;
inline constexpr uint32_t kClapHasSecondsTimeline = 1u << 2;
inline constexpr uint32_t kClapHasTimeSignature = 1u << 3;
inline constexpr uint32_t kClapIsPlaying = 1u << 4;
inline constexpr uint32_t kClapFlags =
    kClapIsPlaying | kClapHasTempo | kClapHasTimeSignature |
    kClapHasSecondsTimeline;

inline double SamplesToSeconds(int64_t samples, double sampleRate) {
    if (sampleRate <= 0.0) return 0.0;
    return static_cast<double>(samples) / sampleRate;
}

inline double Vst2SamplePos(int64_t samples) {
    return static_cast<double>(samples);
}

inline double Vst2NanoSeconds(int64_t samples, double sampleRate) {
    return SamplesToSeconds(samples, sampleRate) * 1e9;
}

inline int64_t ClapSecondsFromSamples(int64_t samples, double sampleRate) {
    const double seconds = SamplesToSeconds(samples, sampleRate);
    return static_cast<int64_t>(seconds * static_cast<double>(1LL << 31) + 0.5);
}

inline int64_t SteadyTime(int64_t samples) { return samples; }

}  // namespace auradsp::transport
