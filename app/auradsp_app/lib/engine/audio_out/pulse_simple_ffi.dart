// pulse_simple_ffi.dart —— PulseAudio simple API 的共享 FFI 类型。
//
// pa_sample_spec / pa_buffer_attr 结构体与 pa_simple_* 函数原型此前在
// audio_out_linux.dart 与 audio_in_linux.dart 各定义一份——PA 的 ABI
// 布局一旦理解漂移，两份镜像就会静默分叉（与 G7-1 viz 镜像单源门禁
// 同类风险）。抽到这里单源定义，两侧只保留各自的库持有与业务逻辑。
import 'dart:ffi';

import 'package:ffi/ffi.dart' show Utf8;

import '../channel_map.dart';

const paStreamPlayback = 1; // PA_STREAM_PLAYBACK
const paStreamRecord = 2; // PA_STREAM_RECORD
const paSampleFloat32Le = 5; // PA_SAMPLE_FLOAT32LE
const paUsecPerSec = 1000000;

/// pa_sample_spec（pulse/sample.h）。
final class PaSampleSpec extends Struct {
  @Int32()
  external int format;
  @Uint32()
  external int rate;
  @Uint8()
  external int channels;
}

// pa_channel_position_t（pulse/channelmap.h）中本项目用到的位置。
const paPosFrontLeft = 1;
const paPosFrontRight = 2;
const paPosFrontCenter = 3;
const paPosRearLeft = 5;
const paPosRearRight = 6;
const paPosLfe = 7;
const paPosSideLeft = 10;
const paPosSideRight = 11;

/// pa_channel_map（pulse/channelmap.h）：uint8 channels + int32 map[32]。
final class PaChannelMap extends Struct {
  @Uint8()
  external int channels;

  @Array(32)
  external Array<Int32> map;
}

/// 扬声器 → PulseAudio 位置/名称表（数据驱动；各宽度布局取
/// channel_map.dart 的 kChmapEngineLayouts，与 C++ 规范序同源）。
const Map<int, int> _paPosBySpeaker = <int, int>{
  chSpkFL: paPosFrontLeft,
  chSpkFR: paPosFrontRight,
  chSpkC: paPosFrontCenter,
  chSpkLFE: paPosLfe,
  chSpkSL: paPosSideLeft,
  chSpkSR: paPosSideRight,
  chSpkBL: paPosRearLeft,
  chSpkBR: paPosRearRight,
};

const Map<int, String> _paNameBySpeaker = <int, String>{
  chSpkFL: 'front-left',
  chSpkFR: 'front-right',
  chSpkC: 'front-center',
  chSpkLFE: 'lfe',
  chSpkSL: 'side-left',
  chSpkSR: 'side-right',
  chSpkBL: 'rear-left',
  chSpkBR: 'rear-right',
};

List<int> _paPositionsFor(int ch) => <int>[
      for (final spk in kChmapEngineLayouts[ch]!) _paPosBySpeaker[spk]!,
    ];

List<String> _paNamesFor(int ch) => <String>[
      for (final spk in kChmapEngineLayouts[ch]!) _paNameBySpeaker[spk]!,
    ];

/// 引擎声道序（channel_map.dart 规范序）在各宽度下的 PA 位置表：
/// 2=FL,FR；4=FL,FR,BL,BR；6=FL,FR,C,LFE,SL,SR；
/// 8=FL,FR,C,LFE,SL,SR,BL,BR。PA 默认 7.1 序把 BL/BR 放在
/// 5/6 位，与引擎序不一致——开流必须显式传本表（LNX-REV-04），
/// 否则侧环绕与后环绕互换出声。
final Map<int, List<int>> engineChannelPositions = <int, List<int>>{
  for (final ch in <int>[2, 4, 6, 8]) ch: _paPositionsFor(ch),
};

/// 引擎序位置的 PA 名称表（与 [engineChannelPositions] 同序同宽）：
/// module-null-sink 的 channel_map 模块参数只认名称串，建虚拟 sink
/// 时用它把 sink 布局钉成引擎序（数值位置与名称必须逐位对应，改一处
/// 必须同改另一处）。
final Map<int, List<String>> engineChannelPositionNames = <int, List<String>>{
  for (final ch in <int>[2, 4, 6, 8]) ch: _paNamesFor(ch),
};

/// 宽度归一到引擎合法集 {2,4,6,8}（其余按 2，与全仓钳制口径一致）。
int normEngineChannels(int channels) =>
    (channels == 4 || channels == 6 || channels == 8) ? channels : 2;

/// [channels] 宽的 channel_map 模块参数值（逗号分隔的 PA 位置名，
/// 引擎序）；2 声道返回空串（调用方据此省略参数、保持历史行为）。
String engineChannelMapArg(int channels) {
  final ch = normEngineChannels(channels);
  if (ch <= 2) return '';
  return engineChannelPositionNames[ch]!.join(',');
}

/// 把引擎序位置表填入原生 pa_channel_map。
void fillEngineChannelMap(Pointer<PaChannelMap> out, int channels) {
  final positions =
      engineChannelPositions[channels] ?? engineChannelPositions[2]!;
  out.ref.channels = positions.length;
  for (var i = 0; i < positions.length; i++) {
    out.ref.map[i] = positions[i];
  }
}

/// pa_buffer_attr（pulse/def.h）。字段以 0xFFFFFFFF(-1) 表示服务端默认。
final class PaBufferAttr extends Struct {
  @Uint32()
  external int maxlength;
  @Uint32()
  external int tlength;
  @Uint32()
  external int prebuf;
  @Uint32()
  external int minreq;
  @Uint32()
  external int fragsize;
}

typedef PaSimpleNewNative = Pointer<Void> Function(
    Pointer<Utf8>, // server (NULL = default)
    Pointer<Utf8>, // name (application name)
    Int32, // dir (PA_STREAM_PLAYBACK / PA_STREAM_RECORD)
    Pointer<Utf8>, // dev (NULL = default)
    Pointer<Utf8>, // stream_name
    Pointer<PaSampleSpec>,
    Pointer<Void>, // channel map (NULL)
    Pointer<PaBufferAttr>,
    Pointer<Int32>); // error
typedef PaSimpleNewDart = Pointer<Void> Function(
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<PaSampleSpec>,
    Pointer<Void>,
    Pointer<PaBufferAttr>,
    Pointer<Int32>);

typedef PaSimpleWriteNative = Int32 Function(
    Pointer<Void>, Pointer<Void>, Size, Pointer<Int32>);
typedef PaSimpleReadNative = Int32 Function(
    Pointer<Void>, Pointer<Void>, Size, Pointer<Int32>);
typedef PaSimpleIoDart = int Function(
    Pointer<Void>, Pointer<Void>, int, Pointer<Int32>);

typedef PaSimpleUnaryNative = Int32 Function(Pointer<Void>, Pointer<Int32>);
typedef PaSimpleUnaryDart = int Function(Pointer<Void>, Pointer<Int32>);

typedef PaSimpleFreeNative = Void Function(Pointer<Void>);
typedef PaSimpleGetLatencyNative = Uint64 Function(
    Pointer<Void>, Pointer<Int32>);
typedef PaStrerrorNative = Pointer<Utf8> Function(Int32);
