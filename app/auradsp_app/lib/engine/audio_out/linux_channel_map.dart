// linux_channel_map.dart — Linux Pulse/ALSA 输出的声道散射/下混表（APP1-74）。
//
// 与 engine/chain/channel_map.h 同口径（标准流序 FL FR C LFE SL SR BL BR）：
//   - 源宽 < 设备宽：按 chmap_stream_pos 离散散射（4ch 的 BL/BR 在 6 宽
//     落 4/5、8 宽落 6/7），未覆盖声道静音；
//   - 源宽 > 设备宽：按 chmap_fold_frame 下混（8→6 SL/SR 为主、BL/BR 折入；
//     8→4 BL/BR 为主、SL/SR 折入；6→4 SL/SR 落 BL/BR 位；→2 按布局折叠）；
//   - ALSA 8 声道设备序为 FL FR C LFE BL BR SL SR（与标准流序的 SL/SR、
//     BL/BR 对调），由 alsaDeviceOrder 在计划层置换。
// 计划按 (srcCh, dstCh) 缓存，write 热路径零分配。
import 'dart:typed_data';

const double _kFold = 0.70710678;

class LinuxChannelTap {
  final int src;
  final double gain;
  const LinuxChannelTap(this.src, this.gain);
}

class LinuxChannelPlan {
  LinuxChannelPlan._(this.srcCh, this.dstCh, this.taps);

  final int srcCh;
  final int dstCh;
  final List<List<LinuxChannelTap>> taps;

  static int _streamPos(int engCh, int streamCh, int c) {
    if (engCh == 4 && c >= 2) {
      if (streamCh == 8) return c + 4;
      if (streamCh == 6) return c + 2;
    }
    return c;
  }

  static int _alsa8ToStream(int d) {
    switch (d) {
      case 4:
        return 6;
      case 5:
        return 7;
      case 6:
        return 4;
      case 7:
        return 5;
      default:
        return d;
    }
  }

  static void _fillDownmix(
      int srcCh, int dstCh, List<List<LinuxChannelTap>> std) {
    if (dstCh == 2) {
      if (srcCh == 4) {
        std[0].addAll(const [LinuxChannelTap(0, 1.0), LinuxChannelTap(2, _kFold)]);
        std[1].addAll(const [LinuxChannelTap(1, 1.0), LinuxChannelTap(3, _kFold)]);
        return;
      }
      if (srcCh == 6) {
        std[0].addAll(const [
          LinuxChannelTap(0, 1.0),
          LinuxChannelTap(2, _kFold),
          LinuxChannelTap(4, _kFold),
        ]);
        std[1].addAll(const [
          LinuxChannelTap(1, 1.0),
          LinuxChannelTap(2, _kFold),
          LinuxChannelTap(5, _kFold),
        ]);
        return;
      }
      if (srcCh == 8) {
        std[0].addAll(const [
          LinuxChannelTap(0, 1.0),
          LinuxChannelTap(2, _kFold),
          LinuxChannelTap(4, _kFold),
          LinuxChannelTap(6, _kFold),
        ]);
        std[1].addAll(const [
          LinuxChannelTap(1, 1.0),
          LinuxChannelTap(2, _kFold),
          LinuxChannelTap(5, _kFold),
          LinuxChannelTap(7, _kFold),
        ]);
        return;
      }
    } else if (srcCh == 8 && dstCh == 6) {
      for (var c = 0; c < 4; c++) {
        std[c].add(LinuxChannelTap(c, 1.0));
      }
      std[4].addAll(const [LinuxChannelTap(4, 1.0), LinuxChannelTap(6, _kFold)]);
      std[5].addAll(const [LinuxChannelTap(5, 1.0), LinuxChannelTap(7, _kFold)]);
      return;
    } else if (srcCh == 8 && dstCh == 4) {
      std[0].addAll(const [LinuxChannelTap(0, 1.0), LinuxChannelTap(2, _kFold)]);
      std[1].addAll(const [LinuxChannelTap(1, 1.0), LinuxChannelTap(2, _kFold)]);
      std[2].addAll(const [LinuxChannelTap(6, 1.0), LinuxChannelTap(4, _kFold)]);
      std[3].addAll(const [LinuxChannelTap(7, 1.0), LinuxChannelTap(5, _kFold)]);
      return;
    } else if (srcCh == 6 && dstCh == 4) {
      std[0].addAll(const [LinuxChannelTap(0, 1.0), LinuxChannelTap(2, _kFold)]);
      std[1].addAll(const [LinuxChannelTap(1, 1.0), LinuxChannelTap(2, _kFold)]);
      std[2].add(const LinuxChannelTap(4, 1.0));
      std[3].add(const LinuxChannelTap(5, 1.0));
      return;
    }
    // 无表组合：顺序截断（与 channel_map.h 回落一致）。
    for (var d = 0; d < dstCh && d < srcCh; d++) {
      std[d].add(LinuxChannelTap(d, 1.0));
    }
  }

  factory LinuxChannelPlan.forWidths(int srcCh, int dstCh,
      {bool alsaDeviceOrder = false}) {
    final std = List<List<LinuxChannelTap>>.generate(
        dstCh, (_) => <LinuxChannelTap>[]);
    if (srcCh == dstCh) {
      for (var c = 0; c < dstCh; c++) {
        std[c].add(LinuxChannelTap(c, 1.0));
      }
    } else if (srcCh < dstCh) {
      for (var c = 0; c < srcCh; c++) {
        final pos = _streamPos(srcCh, dstCh, c);
        if (pos < dstCh) std[pos].add(LinuxChannelTap(c, 1.0));
      }
    } else {
      _fillDownmix(srcCh, dstCh, std);
    }
    final taps = List<List<LinuxChannelTap>>.generate(dstCh, (d) {
      final s = alsaDeviceOrder && dstCh == 8 ? _alsa8ToStream(d) : d;
      return List<LinuxChannelTap>.unmodifiable(std[s]);
    });
    return LinuxChannelPlan._(srcCh, dstCh, taps);
  }

  void writeFloat(Float32List src, int srcOffset, Float32List dst,
      int dstOffset, int frames) {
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

  void writeInt16(Float32List src, int srcOffset, Int16List dst,
      int dstOffset, int frames) {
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
