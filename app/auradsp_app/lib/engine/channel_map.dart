// channel_map.dart — 引擎规范声道序、流↔引擎重映射与输出计划的统一数据表。
//
// 单一真相在 engine/chain/channel_map.h + engine/chain/channel_mask.h；
// 本文件是 Dart 侧唯一镜像，所有本地泵/输出（WASAPI、PulseAudio、ALSA）
// 与声道掩码路径共用同一张布局表，不再各自手写下混/散射表。
//
// 规范序（与 speaker_layout.h / C++ 同口径）：
//   2=FL FR；4=FL FR BL BR；6=FL FR C LFE SL SR；
//   8=FL FR C LFE SL SR BL BR；奇宽见 kChmapEngineLayouts。
import 'dart:typed_data';

const int chSpkNone = -1;
const int chSpkFL = 0;
const int chSpkFR = 1;
const int chSpkC = 2;
const int chSpkLFE = 3;
const int chSpkSL = 4;
const int chSpkSR = 5;
const int chSpkBL = 6;
const int chSpkBR = 7;
const int chSpkBC = 8;
const int chSpkFLC = 9;
const int chSpkFRC = 10;

/// 折叠系数：标准 -3 dB（1/sqrt(2)），与 C++ kChmapFoldK 同值。
const double kChmapFoldK = 0.70710678;

/// 各宽度引擎规范序扬声器表（数据驱动唯一表）。
const Map<int, List<int>> kChmapEngineLayouts = <int, List<int>>{
  1: <int>[chSpkFL],
  2: <int>[chSpkFL, chSpkFR],
  3: <int>[chSpkFL, chSpkFR, chSpkC],
  4: <int>[chSpkFL, chSpkFR, chSpkBL, chSpkBR],
  5: <int>[chSpkFL, chSpkFR, chSpkC, chSpkSL, chSpkSR],
  6: <int>[chSpkFL, chSpkFR, chSpkC, chSpkLFE, chSpkSL, chSpkSR],
  7: <int>[
    chSpkFL,
    chSpkFR,
    chSpkC,
    chSpkLFE,
    chSpkSL,
    chSpkSR,
    chSpkBC,
  ],
  8: <int>[
    chSpkFL,
    chSpkFR,
    chSpkC,
    chSpkLFE,
    chSpkSL,
    chSpkSR,
    chSpkBL,
    chSpkBR,
  ],
};

List<int>? chmapEngineLayout(int ch) => kChmapEngineLayouts[ch];

int chmapEngineSpeakerAt(int ch, int pos) {
  if (pos < 0) return chSpkNone;
  final layout = kChmapEngineLayouts[ch];
  if (layout == null || pos >= layout.length) return chSpkNone;
  return layout[pos];
}

int chmapEnginePosOfSpeaker(int ch, int speaker) {
  if (speaker == chSpkNone) return -1;
  final layout = kChmapEngineLayouts[ch];
  if (layout == null) return -1;
  for (var i = 0; i < layout.length; i++) {
    if (layout[i] == speaker) return i;
  }
  return -1;
}

/// 引擎声道 c 在 streamCh 宽的流中的位置（离散映射表）。
/// 与 C++ chmap_stream_pos 逐项一致；无对应槽返回 -1。
int chmapStreamPos(int engCh, int streamCh, int c) {
  if (engCh < 1 || engCh > 8 || streamCh < 1 || streamCh > 8) return -1;
  if (c < 0 || c >= engCh) return -1;
  final spk = chmapEngineSpeakerAt(engCh, c);
  if (spk == chSpkNone) return -1;
  final pos = chmapEnginePosOfSpeaker(streamCh, spk);
  if (pos >= 0) return pos;
  if (spk == chSpkBL || spk == chSpkBR) {
    if (chmapEnginePosOfSpeaker(engCh, chSpkSL) >= 0 ||
        chmapEnginePosOfSpeaker(engCh, chSpkSR) >= 0) {
      return -1;
    }
    return chmapEnginePosOfSpeaker(
      streamCh,
      spk == chSpkBL ? chSpkSL : chSpkSR,
    );
  }
  if (spk == chSpkSL || spk == chSpkSR) {
    if (chmapEnginePosOfSpeaker(engCh, chSpkBL) >= 0 ||
        chmapEnginePosOfSpeaker(engCh, chSpkBR) >= 0) {
      return -1;
    }
    return chmapEnginePosOfSpeaker(
      streamCh,
      spk == chSpkSL ? chSpkBL : chSpkBR,
    );
  }
  return -1;
}

/// 矩阵下混一帧：srcCh 宽流帧 → dstCh 宽（任意宽度，含奇宽）。
/// 与 C++ chmap_fold_frame 逐项一致。
void chmapFoldFrame(
  Float32List src,
  int srcOff,
  int srcCh,
  Float32List dst,
  int dstOff,
  int dstCh,
) {
  if (srcCh <= 0 || dstCh <= 0 || srcCh > 8 || dstCh > 8) return;
  for (var c = 0; c < dstCh; c++) {
    dst[dstOff + c] = 0.0;
  }
  const k = kChmapFoldK;
  final srcHasSL = chmapEnginePosOfSpeaker(srcCh, chSpkSL) >= 0;
  final srcHasBL = chmapEnginePosOfSpeaker(srcCh, chSpkBL) >= 0;
  final dstFL = chmapEnginePosOfSpeaker(dstCh, chSpkFL);
  final dstFR = chmapEnginePosOfSpeaker(dstCh, chSpkFR);
  final dstSL = chmapEnginePosOfSpeaker(dstCh, chSpkSL);
  final dstSR = chmapEnginePosOfSpeaker(dstCh, chSpkSR);
  final dstBL = chmapEnginePosOfSpeaker(dstCh, chSpkBL);
  final dstBR = chmapEnginePosOfSpeaker(dstCh, chSpkBR);
  final dstBC = chmapEnginePosOfSpeaker(dstCh, chSpkBC);
  for (var c = 0; c < srcCh; c++) {
    final spk = chmapEngineSpeakerAt(srcCh, c);
    if (spk == chSpkNone) continue;
    final v = src[srcOff + c];
    final pos = chmapEnginePosOfSpeaker(dstCh, spk);
    if (pos >= 0) {
      dst[dstOff + pos] += v;
      continue;
    }
    if (spk == chSpkLFE) {
      continue;
    } else if (spk == chSpkC) {
      if (dstFL >= 0) dst[dstOff + dstFL] += v * k;
      if (dstFR >= 0) dst[dstOff + dstFR] += v * k;
    } else if (spk == chSpkSL || spk == chSpkSR) {
      if (dstBL >= 0 && dstBR >= 0) {
        final f = srcHasBL ? k : 1.0;
        dst[dstOff + (spk == chSpkSL ? dstBL : dstBR)] += v * f;
      } else if (spk == chSpkSL) {
        if (dstFL >= 0) dst[dstOff + dstFL] += v * k;
      } else {
        if (dstFR >= 0) dst[dstOff + dstFR] += v * k;
      }
    } else if (spk == chSpkBL || spk == chSpkBR) {
      if (dstSL >= 0 && dstSR >= 0) {
        if (srcHasSL) {
          if (dstBC >= 0) {
            dst[dstOff + dstBC] += v * k;
          } else {
            dst[dstOff + (spk == chSpkBL ? dstSL : dstSR)] += v * k;
          }
        } else {
          dst[dstOff + (spk == chSpkBL ? dstSL : dstSR)] += v;
        }
      } else if (dstBC >= 0) {
        dst[dstOff + dstBC] += v * k;
      } else if (spk == chSpkBL) {
        if (dstFL >= 0) dst[dstOff + dstFL] += v * k;
      } else {
        if (dstFR >= 0) dst[dstOff + dstFR] += v * k;
      }
    } else if (spk == chSpkBC) {
      if (dstBL >= 0 && dstBR >= 0) {
        dst[dstOff + dstBL] += v * k;
        dst[dstOff + dstBR] += v * k;
      } else if (dstSL >= 0 && dstSR >= 0) {
        dst[dstOff + dstSL] += v * k;
        dst[dstOff + dstSR] += v * k;
      } else {
        if (dstFL >= 0) dst[dstOff + dstFL] += v * k;
        if (dstFR >= 0) dst[dstOff + dstFR] += v * k;
      }
    }
  }
}

void chmapFold(
  Float32List src,
  int srcOff,
  int srcCh,
  Float32List dst,
  int dstOff,
  int dstCh,
  int frames,
) {
  for (var f = 0; f < frames; f++) {
    chmapFoldFrame(
      src,
      srcOff + f * srcCh,
      srcCh,
      dst,
      dstOff + f * dstCh,
      dstCh,
    );
  }
}

/// 离散 gather：流（streamCh 宽）→ 引擎缓冲（engCh 宽）。
void chmapGatherDiscrete(
  Float32List src,
  int srcOff,
  int streamCh,
  Float32List dst,
  int dstOff,
  int engCh,
  int frames,
) {
  for (var f = 0; f < frames; f++) {
    for (var c = 0; c < engCh; c++) {
      final pos = chmapStreamPos(engCh, streamCh, c);
      dst[dstOff + f * engCh + c] = (pos >= 0 && pos < streamCh)
          ? src[srcOff + f * streamCh + pos]
          : 0.0;
    }
  }
}

/// 离散 scatter：引擎缓冲（engCh 宽）→ 流（streamCh 宽）。
void chmapScatterDiscrete(
  Float32List src,
  int srcOff,
  int engCh,
  Float32List dst,
  int dstOff,
  int streamCh,
  int frames,
) {
  for (var f = 0; f < frames; f++) {
    final dBase = dstOff + f * streamCh;
    for (var s = 0; s < streamCh; s++) {
      dst[dBase + s] = 0.0;
    }
    for (var c = 0; c < engCh; c++) {
      final pos = chmapStreamPos(engCh, streamCh, c);
      if (pos >= 0 && pos < streamCh) {
        dst[dBase + pos] = src[srcOff + f * engCh + c];
      }
    }
  }
}

/// 统一宽适配入口：与 C++ auradsp_remap_channels 同口径。
/// mode=1（离散）：收窄 gather、扩展 scatter；mode=0（矩阵）：
/// 收窄 fold、扩展 scatter。
void chmapRemap(
  Float32List src,
  int srcOff,
  int srcCh,
  Float32List dst,
  int dstOff,
  int dstCh,
  int frames,
  int mode,
) {
  if (srcCh == dstCh) {
    if (srcOff == dstOff) return;
    for (var f = 0; f < frames; f++) {
      for (var c = 0; c < srcCh; c++) {
        dst[dstOff + f * dstCh + c] = src[srcOff + f * srcCh + c];
      }
    }
    return;
  }
  if (mode != 0) {
    if (dstCh < srcCh) {
      chmapGatherDiscrete(src, srcOff, srcCh, dst, dstOff, dstCh, frames);
    } else {
      chmapScatterDiscrete(src, srcOff, srcCh, dst, dstOff, dstCh, frames);
    }
  } else if (dstCh < srcCh) {
    chmapFold(src, srcOff, srcCh, dst, dstOff, dstCh, frames);
  } else {
    chmapScatterDiscrete(src, srcOff, srcCh, dst, dstOff, dstCh, frames);
  }
}

/// 单个输出槽的混音抽头（src 声道号 + 增益）。
final class ChannelTap {
  final int src;
  final double gain;
  const ChannelTap(this.src, this.gain);
}

/// 由统一表生成的输出计划：把 srcCh 宽规范流写入 dstCh 宽目标序。
/// 不手写第二份下混表——抽头直接由 chmapFoldFrame/chmapScatterDiscrete
/// 的单位基向量求得，保证与 C++ 表逐项一致。
class ChannelPlan {
  ChannelPlan._(this.srcCh, this.dstCh, this.taps);

  final int srcCh;
  final int dstCh;
  final List<List<ChannelTap>> taps;

  factory ChannelPlan.forWidths(
    int srcCh,
    int dstCh, {
    List<int>? dstOrder,
  }) {
    final std = List<List<ChannelTap>>.generate(
      dstCh,
      (_) => <ChannelTap>[],
    );
    if (srcCh == dstCh) {
      for (var c = 0; c < dstCh; c++) {
        std[c].add(ChannelTap(c, 1.0));
      }
    } else if (srcCh < dstCh) {
      final src = Float32List(srcCh);
      final dst = Float32List(dstCh);
      for (var c = 0; c < srcCh; c++) {
        for (var i = 0; i < srcCh; i++) {
          src[i] = i == c ? 1.0 : 0.0;
        }
        chmapScatterDiscrete(src, 0, srcCh, dst, 0, dstCh, 1);
        for (var d = 0; d < dstCh; d++) {
          if (dst[d] != 0.0) std[d].add(ChannelTap(c, dst[d].toDouble()));
        }
      }
    } else {
      final src = Float32List(srcCh);
      final dst = Float32List(dstCh);
      for (var c = 0; c < srcCh; c++) {
        for (var i = 0; i < srcCh; i++) {
          src[i] = i == c ? 1.0 : 0.0;
        }
        chmapFoldFrame(src, 0, srcCh, dst, 0, dstCh);
        for (var d = 0; d < dstCh; d++) {
          if (dst[d] != 0.0) std[d].add(ChannelTap(c, dst[d].toDouble()));
        }
      }
    }
    final taps = List<List<ChannelTap>>.generate(dstCh, (d) {
      final srcIdx = (dstOrder != null && dstOrder.length == dstCh)
          ? dstOrder[d]
          : d;
      return List<ChannelTap>.unmodifiable(std[srcIdx]);
    });
    return ChannelPlan._(srcCh, dstCh, taps);
  }

  void writeFloat(
    Float32List src,
    int srcOffset,
    Float32List dst,
    int dstOffset,
    int frames,
  ) {
    for (var f = 0; f < frames; f++) {
      final sBase = srcOffset + f * srcCh;
      final dBase = dstOffset + f * dstCh;
      for (var d = 0; d < dstCh; d++) {
        var v = 0.0;
        for (final tap in taps[d]) {
          v += src[sBase + tap.src] * tap.gain;
        }
        dst[dBase + d] = v;
      }
    }
  }

  void writeInt16(
    Float32List src,
    int srcOffset,
    Int16List dst,
    int dstOffset,
    int frames,
  ) {
    for (var f = 0; f < frames; f++) {
      final sBase = srcOffset + f * srcCh;
      final dBase = dstOffset + f * dstCh;
      for (var d = 0; d < dstCh; d++) {
        var v = 0.0;
        for (final tap in taps[d]) {
          v += src[sBase + tap.src] * tap.gain;
        }
        if (v < -1.0) v = -1.0;
        if (v > 1.0) v = 1.0;
        dst[dBase + d] = (v * 32767.0).round();
      }
    }
  }
}
