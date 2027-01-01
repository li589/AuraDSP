// linux_channel_map.dart — Linux Pulse/ALSA 输出声道适配（统一表委托层）。
//
// 散射/下混/ALSA 8 声道设备序表体已收编至 engine/channel_map.dart
// （与 engine/chain/channel_map.h 同源）；本文件只保留 Linux 输出侧类名
// 与 ALSA 8 宽设备序置换（FL FR C LFE BL BR SL SR → 标准序索引）。
import 'dart:typed_data';

import '../channel_map.dart';

class LinuxChannelTap {
  final int src;
  final double gain;
  const LinuxChannelTap(this.src, this.gain);
}

class LinuxChannelPlan {
  LinuxChannelPlan._(this.srcCh, this.dstCh, this._plan, this.taps);

  final int srcCh;
  final int dstCh;
  final ChannelPlan _plan;
  final List<List<LinuxChannelTap>> taps;

  /// ALSA 8ch 设备序（FL FR C LFE BL BR SL SR）相对规范序的槽位置换。
  static const List<int> _alsa8DeviceOrder = <int>[0, 1, 2, 3, 6, 7, 4, 5];

  factory LinuxChannelPlan.forWidths(int srcCh, int dstCh,
      {bool alsaDeviceOrder = false}) {
    final plan = ChannelPlan.forWidths(
      srcCh,
      dstCh,
      dstOrder: alsaDeviceOrder && dstCh == 8 ? _alsa8DeviceOrder : null,
    );
    final taps = List<List<LinuxChannelTap>>.generate(
      dstCh,
      (d) => List<LinuxChannelTap>.unmodifiable(
        plan.taps[d].map((t) => LinuxChannelTap(t.src, t.gain)),
      ),
    );
    return LinuxChannelPlan._(srcCh, dstCh, plan, taps);
  }

  void writeFloat(Float32List src, int srcOffset, Float32List dst,
      int dstOffset, int frames) {
    _plan.writeFloat(src, srcOffset, dst, dstOffset, frames);
  }

  void writeInt16(Float32List src, int srcOffset, Int16List dst,
      int dstOffset, int frames) {
    _plan.writeInt16(src, srcOffset, dst, dstOffset, frames);
  }
}
