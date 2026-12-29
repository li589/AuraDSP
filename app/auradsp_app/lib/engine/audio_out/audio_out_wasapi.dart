// audio_out_wasapi.dart —— Windows WASAPI 设备输出（COM vtable 直调）。
//
// M4 由 lib/engine/audio_device.dart + audio_guid.dart 合并拆出：
//   - 独立 library（原为 audio_isolate.dart 的 part），只暴露 AudioOut 实现；
//   - 设备位深/声道转换随实现内聚（write 内完成 GetBuffer→转换→ReleaseBuffer）。
// 行为与拆分前等价：COM vtable 索引、HRESULT 检查、端点排障日志均未改。
//
// WASAPI：shared 模式轮询推（v1；event-driven 待后续迭代，CPU 开销可忽略）。
// COM vtable 索引按 x64 ABI 手写（IUnknown 0-2 起）。
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/error_sink.dart';
import '../channel_mask.dart';
import '../debug_log.dart';
import 'audio_out.dart';

/* ---------------- GUID ---------------- */

final class Guid extends Struct {
  @Uint32()
  external int d1;
  @Uint16()
  external int d2;
  @Uint16()
  external int d3;
  @Array(8)
  external Array<Uint8> d4;

  static Pointer<Guid> alloc(String s) {
    final p = malloc<Guid>();
    final hex = s.replaceAll('-', '');
    p.ref.d1 = int.parse(hex.substring(0, 8), radix: 16);
    p.ref.d2 = int.parse(hex.substring(8, 12), radix: 16);
    p.ref.d3 = int.parse(hex.substring(12, 16), radix: 16);
    for (var i = 0; i < 8; i++) {
      p.ref.d4[i] = int.parse(hex.substring(16 + i * 2, 18 + i * 2), radix: 16);
    }
    return p;
  }
}

const _iidDeviceEnumerator = 'A95664D2-9614-4F35-A746-DE8DB63617E6';
const _clsidDeviceEnumerator = 'BCDE0395-E52F-467C-8E3D-C4579291692E';
const _iidAudioClient = '1CB9AD4C-DBFA-4C32-B178-C2F568A703B2';
const _iidAudioRenderClient = 'F294ACFC-3146-4483-A7BF-ADDCA7C260E2';

// KSDATAFORMAT_SUBTYPE_* 在 WAVEFORMATEXTENSIBLE 内存中的小端字节
// {00000003-0000-0010-8000-00AA00389B71} IEEE_FLOAT
const _subFloatLe = [
  0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
  0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71
];
// {00000001-0000-0010-8000-00AA00389B71} PCM
const _subPcmLe = [
  0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
  0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71
];

bool _matchLe(Pointer<Uint8> b, int off, List<int> want) {
  for (var i = 0; i < want.length; i++) {
    if (b[off + i] != want[i]) return false;
  }
  return true;
}

Pointer<T> _vt<T extends NativeType>(Pointer<Void> obj, int index) {
  final vtbl = obj.cast<Pointer<Pointer<Void>>>().value;
  return vtbl[index].cast<T>();
}

void _comReleaseRaw(Pointer<Void> obj) {
  // IUnknown::Release = vtable 索引 2
  _vt<NativeFunction<Uint32 Function(Pointer<Void>)>>(obj, 2)
      .asFunction<int Function(Pointer<Void>)>()(obj);
}

int _rawAddress(Map<String, dynamic> raw, String key) {
  final v = raw[key];
  if (v is! num) throw StateError('wasapi raw missing $key');
  final addr = v.toInt();
  if (addr == 0) throw StateError('wasapi raw null $key');
  return addr;
}

/// WAVEFORMATEX / WAVEFORMATEXTENSIBLE 兼容读取
final class WavFormatEx {
  final int formatTag, channels, sampleRate, bitsPerSample;
  final bool isFloat;
  final int channelMask;
  final Pointer<Uint8> raw;
  WavFormatEx._(this.raw, this.formatTag, this.channels, this.sampleRate,
      this.bitsPerSample, this.isFloat, this.channelMask);

  static WavFormatEx read(Pointer<Void> p) {
    final b = p.cast<Uint8>();
    int u16(int o) => b[o] | (b[o + 1] << 8);
    int u32(int o) =>
        b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
    final tag = u16(0);
    final ch = u16(2);
    final rate = u32(4);
    final bits = u16(14);
    final cbSize = u16(16);
    var isFloat = tag == 3;
    var mask = 0;
    if (tag == 0xFFFE && cbSize >= 22) {
      mask = u32(20);
      // EXTENSIBLE: SubFormat GUID @ 偏移 24；Data1/2/3 在内存为小端，按小端字节比较
      if (_matchLe(b, 24, _subFloatLe)) {
        isFloat = true;
      } else if (_matchLe(b, 24, _subPcmLe)) {
        isFloat = false;
      }
    }
    return WavFormatEx._(b, tag, ch, rate, bits, isFloat, mask)
      .._cbSize = cbSize;
  }

  /// 从 worker 回传的字段重建（COM 对象在 worker 创建，音频 isolate
  /// 只持有原始指针；raw 仅在 init 协商期使用，握手后不再需要）。
  factory WavFormatEx.fromFields({
    required int formatTag,
    required int channels,
    required int sampleRate,
    required int bitsPerSample,
    required bool isFloat,
    int channelMask = 0,
  }) => WavFormatEx._(
    nullptr,
    formatTag,
    channels,
    sampleRate,
    bitsPerSample,
    isFloat,
    channelMask,
  );

  /// 结构总字节数（18 字节固定头 + cbSize 扩展），用于整块复制后改采样率。
  int get totalBytes => 18 + _cbSize;
  int _cbSize = 0;

  /// 复制一份，把 nSamplesPerSec（偏移 4）改成 [rate]，并按新速率重算
  /// nAvgBytesPerSec（偏移 8 = rate × nBlockAlign）。
  ///
  /// 这是请求非设备原生采样率的安全做法：保留 formatTag / channels /
  /// bitsPerSample / channel mask / SubFormat GUID，只改速率相关两处，
  /// 避免手搓 WAVEFORMATEXTENSIBLE 触发 AUDCLNT_E_INVALID_FORMAT。
  /// 注意：只改 nSamplesPerSec 而漏改 nAvgBytesPerSec 会让结构自相矛盾，
  /// WASAPI 直接 E_INVALIDARG（0x80070057）——正是之前 44100 被拒的原因。
  /// shared 模式下 Windows 会自行重采样到设备原生率。
  Pointer<Uint8> cloneWithRate(int rate) {
    if (raw == nullptr) {
      throw StateError('WavFormatEx.cloneWithRate: raw format unavailable');
    }
    final out = malloc<Uint8>(totalBytes);
    for (var i = 0; i < totalBytes; i++) {
      out[i] = raw[i];
    }
    final b = out;
    b[4] = rate & 0xFF;
    b[5] = (rate >> 8) & 0xFF;
    b[6] = (rate >> 16) & 0xFF;
    b[7] = (rate >> 24) & 0xFF;
    final blockAlign = b[12] | (b[13] << 8);
    final avg = rate * blockAlign;
    b[8] = avg & 0xFF;
    b[9] = (avg >> 8) & 0xFF;
    b[10] = (avg >> 16) & 0xFF;
    b[11] = (avg >> 24) & 0xFF;
    return out;
  }
}

/// 引擎槽在设备流中的位置——engine/chain/channel_map.h 的
/// chmap_stream_pos 的 Dart 镜像（数值单一真相在 C++ 侧，此处
/// 只镜像）：仅引擎 4 声道（Quad）分叉，后置对在 8 宽设备流
/// 取 +4、6 宽取 +2；其余宽度恒等。
@visibleForTesting
int wasapiEngineSlotPos(int srcCh, int devCh, int slot) {
  if (srcCh == 4 && slot >= 2) {
    if (devCh == 8) return slot + 4;
    if (devCh == 6) return slot + 2;
  }
  return slot;
}

/// 设备声道 → 引擎槽的逆映射（-1 = 静音）：_writeToDevice 据此
/// 把引擎输出按布局散射进设备缓冲（2026-12-02 真机定罪：旧
/// 实现顺序拷贝/补零，4.0 的 BL/BR 被直写到设备 C/LFE 位置，
/// 离散/矩阵同症；桥 / APO / ASIO 都走 chmap_scatter_discrete，
/// 本地 WASAPI 漏了统一——回归测试 wasapi_write_mapping_test
/// 钉住）。srcCh > devCh 时回落顺序截断：管线/捕获模式下引擎
/// 声道数已被能力钳（min{设备, 用户}）钳到 ≤ 设备声道，此路
/// 不可达，仅作防御保留。
@visibleForTesting
List<int> wasapiInverseChannelMap(int srcCh, int devCh) {
  final inv = List<int>.filled(devCh, -1);
  if (srcCh > devCh) {
    for (var d = 0; d < devCh; d++) {
      inv[d] = d;
    }
    return inv;
  }
  for (var c = 0; c < srcCh; c++) {
    inv[wasapiEngineSlotPos(srcCh, devCh, c)] = c;
  }
  return inv;
}

/// 把引擎输出（stereo interleaved）按设备混音格式写入 WASAPI 缓冲。
/// 共享模式通常为 float32，但部分驱动为 int32/int16——按位深正确转换。
/// src 可为 Nch 交织（srcCh），按 wasapiInverseChannelMap 的布局
/// 散射写入（不再顺序截断/补零，见该函数注释）。
void _writeToDevice(WavFormatEx mix, Pointer<Float> devOut, int frames,
    int devCh, Float32List src, {int srcCh = 2}) {
  void put(int i, double v) {
    final c = v.clamp(-1.0, 1.0);
    if (mix.isFloat) {
      devOut[i] = c;
    } else if (mix.bitsPerSample == 16) {
      devOut.cast<Int16>()[i] = (c * 32767).toInt();
    } else {
      devOut.cast<Int32>()[i] = (c * 2147483647).toInt();
    }
  }

  if (devCh == 2 && srcCh == 2) {
    if (mix.isFloat) {
      devOut.asTypedList(frames * 2).setRange(0, frames * 2, src);
      return;
    }
    for (var i = 0; i < frames * 2; i++) {
      put(i, src[i]);
    }
    return;
  }
  final map = wasapiOutputChannelMap(srcCh, devCh, mix.channelMask);
  for (var f = 0; f < frames; f++) {
    for (var d = 0; d < devCh; d++) {
      final c = d < map.length ? map[d] : -1;
      put(f * devCh + d, c >= 0 && c < srcCh ? src[f * srcCh + c] : 0.0);
    }
  }
}

/// WASAPI 输出（COM vtable 直调，全部显式 Dart 签名）
final class WasapiOut implements AudioOut {
  // 40 ms shared-mode buffer (was 20 ms): the pump polls every 5 ms and
  // the engine returned 1056 frames (22 ms). A single isolate stall over
  // one period produced an audible dropout. 40 ms absorbs typical command/
  // GC jitter while keeping interaction latency far below the old ring
  // backlog. Both Initialize calls (native + requested-rate fallback) use it.
  static const int _kSharedBuffer100Ns = 400000;
  @override
  bool get supportsInvalidationReinit => true;

  final DynamicLibrary ole32 = DynamicLibrary.open('ole32.dll');

  late final int Function(Pointer<Guid>, Pointer<Void>, int, Pointer<Guid>,
          Pointer<Pointer<Void>>) coCreateInstance = ole32
      .lookup<
          NativeFunction<
              Int32 Function(Pointer<Guid>, Pointer<Void>, Uint32,
                  Pointer<Guid>, Pointer<Pointer<Void>>)>>('CoCreateInstance')
      .asFunction<int Function(Pointer<Guid>, Pointer<Void>, int, Pointer<Guid>,
          Pointer<Pointer<Void>>)>();

  late final int Function(int, int) coInitializeEx = ole32
      .lookup<NativeFunction<Int32 Function(IntPtr, Uint32)>>('CoInitializeEx')
      .asFunction<int Function(int, int)>();

  late final void Function(Pointer<Void>) coTaskMemFree = ole32
      .lookup<NativeFunction<Void Function(Pointer<Void>)>>('CoTaskMemFree')
      .asFunction();

  // 渲染热路径 vtable 方法（init 末段绑定）
  late final int Function(Pointer<Void>, Pointer<Uint32>) getCurrentPadding;
  late final int Function(Pointer<Void>, int, Pointer<Pointer<Uint8>>)
      getBufferFn;
  late final int Function(Pointer<Void>, int, int) releaseBufferFn;
  late final int Function(Pointer<Void>) startFn, stopFn;

  late final Pointer<Void> enumerator, device, client, renderClient;

  // APP1-75：已取得 COM 接口记账，dispose/init 失败逆序 Release
  final Set<String> _comHeld = {};

  void _comRelease(Pointer<Void> obj) => _comReleaseRaw(obj);

  /// 释放 worker 回传但尚未被 fromRaw 接管的裸 COM 指针（逆序）。
  static void releaseRaw(Map<String, dynamic> raw) {
    for (final key in ['renderClient', 'client', 'device', 'enumerator']) {
      final v = raw[key];
      if (v is! num || v.toInt() == 0) continue;
      try {
        _comReleaseRaw(Pointer<Void>.fromAddress(v.toInt()));
      } catch (e, st) {
        swallow(e, st);
      }
    }
  }

  /// 幂等释放全部 COM 接口（逆序）。stop 后实例丢弃/init 失败
  /// 时调用；重复调用无操作。
  void dispose() {
    for (final name in ['renderClient', 'client', 'device', 'enumerator']) {
      if (!_comHeld.remove(name)) continue;
      try {
        _comRelease(switch (name) {
          'renderClient' => renderClient,
          'client' => client,
          'device' => device,
          _ => enumerator,
        });
      } catch (e, st) {
        swallow(e, st);
      }
    }
    started = false;
  }
  late final WavFormatEx mix;
  @override
  late final int bufferFrames;

  @override
  bool started = false;

  /// 本次 init 选中的端点实名（排障用；_hr 失败时拼进异常，红屏直接见名）。
  String endpointName = '';

  /// 指定端点 ID（MMDevice id）：非空时 init 改走
  /// IMMDeviceEnumerator::GetDevice 按 ID 打开（管线本地
  /// 捕获链按 pipelineOutputDevice 重建输出用）；空 = 系统
  /// 默认端点（既有行为）。init 前赋值，init 后只读。
  String endpointId = '';

  /// 实际协商到的设备采样率（供泵循环/引擎建链使用）。
  @override
  int get sampleRate => mix.sampleRate;

  /// 实际协商到的设备声道数。
  @override
  int get channels => mix.channels;

  @override
  void init({int? requestedSampleRate}) {
    try {
      _initImpl(requestedSampleRate: requestedSampleRate);
    } catch (e) {
      dispose(); // APP1-75 init 失败释放已取得接口
      rethrow; // 异常原样上抛调用方，不在此吞没
    }
  }

  /// 把 init 取得的 COM 接口所有权交给调用方（Phase 2c：控制面 worker
  /// 创建、音频 isolate 使用）。调用后本实例不再 Release 这些接口。
  Map<String, dynamic> detachRaw() {
    final raw = <String, dynamic>{
      'enumerator': enumerator.address,
      'device': device.address,
      'client': client.address,
      'renderClient': renderClient.address,
      'bufferFrames': bufferFrames,
      'endpointName': endpointName,
      'endpointId': endpointId,
      'mix': {
        'formatTag': mix.formatTag,
        'channels': mix.channels,
        'sampleRate': mix.sampleRate,
        'bitsPerSample': mix.bitsPerSample,
        'isFloat': mix.isFloat,
        'channelMask': mix.channelMask,
      },
    };
    _comHeld.clear();
    started = false;
    return raw;
  }

  WasapiOut();

  /// 在音频 isolate 侧用 worker 回传的原始指针重建轻量 wrapper：
  /// 只做 CoInitializeEx(MTA) 与 vtable 绑定，不创建任何 COM 对象。
  WasapiOut.fromRaw(Map<String, dynamic> raw) {
    try {
      enumerator = Pointer<Void>.fromAddress(_rawAddress(raw, 'enumerator'));
      _comHeld.add('enumerator');
      device = Pointer<Void>.fromAddress(_rawAddress(raw, 'device'));
      _comHeld.add('device');
      client = Pointer<Void>.fromAddress(_rawAddress(raw, 'client'));
      _comHeld.add('client');
      renderClient =
          Pointer<Void>.fromAddress(_rawAddress(raw, 'renderClient'));
      _comHeld.add('renderClient');
      final mixMap = Map<String, dynamic>.from(raw['mix'] as Map);
      mix = WavFormatEx.fromFields(
        formatTag: (mixMap['formatTag'] as num).toInt(),
        channels: (mixMap['channels'] as num).toInt(),
        sampleRate: (mixMap['sampleRate'] as num).toInt(),
        bitsPerSample: (mixMap['bitsPerSample'] as num).toInt(),
        isFloat: mixMap['isFloat'] == true,
        channelMask: (mixMap['channelMask'] as num?)?.toInt() ?? 0,
      );
      bufferFrames = (raw['bufferFrames'] as num).toInt();
      endpointName = (raw['endpointName'] as String?) ?? '';
      endpointId = (raw['endpointId'] as String?) ?? '';
      final hr = coInitializeEx(0, 0x0); // COINIT_MULTITHREADED
      if (hr < 0 && hr != -2147417850) {
        throw StateError('CoInitializeEx hr=$hr');
      }
      getCurrentPadding = _vt<NativeFunction<
              Int32 Function(Pointer<Void>, Pointer<Uint32>)>>(client, 6)
          .asFunction<int Function(Pointer<Void>, Pointer<Uint32>)>();
      getBufferFn = _vt<NativeFunction<
              Int32 Function(Pointer<Void>, Int32,
                  Pointer<Pointer<Uint8>>)>>(renderClient, 3)
          .asFunction<
              int Function(Pointer<Void>, int, Pointer<Pointer<Uint8>>)>();
      releaseBufferFn = _vt<NativeFunction<
              Int32 Function(Pointer<Void>, Int32, Uint32)>>(renderClient, 4)
          .asFunction<int Function(Pointer<Void>, int, int)>();
      startFn = _vt<NativeFunction<Int32 Function(Pointer<Void>)>>(client, 10)
          .asFunction<int Function(Pointer<Void>)>();
      stopFn = _vt<NativeFunction<Int32 Function(Pointer<Void>)>>(client, 11)
          .asFunction<int Function(Pointer<Void>)>();
    } catch (e) {
      dispose();
      rethrow;
    }
  }

  void _initImpl({int? requestedSampleRate}) {
    dbgLog('WASAPI init: begin');
    final hr = coInitializeEx(0, 0x0); // COINIT_MULTITHREADED
    dbgLog('CoInitializeEx hr=$hr');
    if (hr < 0 && hr != -2147417850) {
      // RPC_E_CHANGED_MODE 可容忍
      throw StateError('CoInitializeEx hr=$hr');
    }
    final clsid = Guid.alloc(_clsidDeviceEnumerator);
    final iidEnum = Guid.alloc(_iidDeviceEnumerator);
    final pEnum = malloc<Pointer<Void>>();
    try {
      _hr('CoCreateInstance',
          coCreateInstance(clsid, nullptr, 23 /*CLSCTX_ALL*/, iidEnum, pEnum));
      enumerator = pEnum.value;
      _comHeld.add('enumerator');
    } finally {
      malloc.free(clsid);
      malloc.free(iidEnum);
      malloc.free(pEnum);
    }

    // ---- 按时序交错绑定/调用（vtable 绑定依赖前一步产出的对象指针） ----

    final pDev = malloc<Pointer<Void>>();
    if (endpointId.isNotEmpty) {
      // IMMDeviceEnumerator::GetDevice(端点 ID)：按 ID 打开指定
      // 设备（vtable 索引 5，紧随 GetDefaultAudioEndpoint）。
      // ID 失效/设备消失由 _hr 抛错，调用方负责回滚。
      final getDevice = _vt<NativeFunction<
              Int32 Function(Pointer<Void>, Pointer<Utf16>,
                  Pointer<Pointer<Void>>)>>(enumerator, 5)
          .asFunction<int Function(Pointer<Void>, Pointer<Utf16>,
              Pointer<Pointer<Void>>)>();
      final idPtr = endpointId.toNativeUtf16();
      try {
        _hr('GetDevice', getDevice(enumerator, idPtr, pDev));
      } finally {
        malloc.free(idPtr);
      }
      dbgLog('GetDevice ok (by endpointId)');
    } else {
      // IMMDeviceEnumerator::GetDefaultAudioEndpoint(eRender=0, eMultimedia=1)
      final getDefaultAudioEndpoint = _vt<NativeFunction<
              Int32 Function(Pointer<Void>, Int32, Int32,
                  Pointer<Pointer<Void>>)>>(enumerator, 4)
          .asFunction<int Function(Pointer<Void>, int, int,
              Pointer<Pointer<Void>>)>();
      _hr('GetDefaultAudioEndpoint',
          getDefaultAudioEndpoint(enumerator, 0, 1, pDev));
      dbgLog('GetDefaultAudioEndpoint ok');
    }
    device = pDev.value;
    _comHeld.add('device');
    malloc.free(pDev);

    // 端点实名（排障用：再报 DEVICE_INVALIDATED 时，日志直接写明是哪块设备，
    // 不用猜默认端点是谁）。PKEY_Device_FriendlyName =
    // {A45C254E-DF1C-4EFD-8020-67D146A850E0},14。best-effort，失败不拦初始化。
    try {
      final openStore = _vt<
              NativeFunction<
                  Int32 Function(
                      Pointer<Void>, Int32, Pointer<Pointer<Void>>)>>(
              device, 4)
          .asFunction<
              int Function(Pointer<Void>, int, Pointer<Pointer<Void>>)>();
      final pStore = malloc<Pointer<Void>>();
      try {
        if (openStore(device, 0, pStore) == 0) {
          final store = pStore.value;
          final getValue = _vt<
                  NativeFunction<
                      Int32 Function(
                          Pointer<Void>, Pointer<Void>, Pointer<Void>)>>(
                  store, 5)
              .asFunction<
                  int Function(
                      Pointer<Void>, Pointer<Void>, Pointer<Void>)>();
          final key = malloc<Uint8>(20);
          final prop = malloc<Uint8>(16);
          try {
            final g =
                Guid.alloc('A45C254E-DF1C-4EFD-8020-67D146A850E0');
            try {
              final gp = g.cast<Uint8>();
              for (var i = 0; i < 16; i++) {
                key[i] = gp[i];
              }
              key[16] = 14;
              key[17] = 0;
              key[18] = 0;
              key[19] = 0;
              for (var i = 0; i < 16; i++) {
                prop[i] = 0;
              }
              if (getValue(store, key.cast(), prop.cast()) == 0) {
                final vt = prop[0] | (prop[1] << 8);
                if (vt == 31) {
                  // VT_LPWSTR：指针在偏移 8（+8 个 Uint8 步进；之前误读偏移 0，
                  // 把 vt 当指针解引用导致启动即 native 崩溃——Dart 拦不住）。
                  final wstr = (prop + 8).cast<Pointer<Utf16>>().value;
                  if (wstr.address != 0) {
                    final name = wstr.toDartString();
                    endpointName = name;
                    dbgLog('endpoint: $name');
                    coTaskMemFree(wstr.cast());
                  }
                }
              }
            } finally {
              malloc.free(g);
            }
          } finally {
            malloc.free(key);
            malloc.free(prop);
          }
          _vt<NativeFunction<Void Function(Pointer<Void>)>>(store, 2)
              .asFunction<void Function(Pointer<Void>)>()(store);
        }
      } finally {
        malloc.free(pStore);
      }
    } catch (e, st) {
      swallow(e, st);
    }

    // 端点状态（1=ACTIVE 2=DISABLED 4=NOTPRESENT 8=UNPLUGGED）：幽灵设备
    // 在这里现形（PnP 列表里 OK 不代表能用）。
    try {
      final getState = _vt<
              NativeFunction<Int32 Function(Pointer<Void>, Pointer<Uint32>)>>(
              device, 6)
          .asFunction<int Function(Pointer<Void>, Pointer<Uint32>)>();
      final pSt = malloc<Uint32>();
      try {
        if (getState(device, pSt) == 0) {
          dbgLog('endpoint state=${pSt.value}');
        }
      } finally {
        malloc.free(pSt);
      }
    } catch (e, st) { swallow(e, st); }

    // IMMDevice::Activate(IID_IAudioClient)
    final activate = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Pointer<Guid>, Uint32, Pointer<Void>,
                Pointer<Pointer<Void>>)>>(device, 3)
        .asFunction<int Function(Pointer<Void>, Pointer<Guid>, int,
            Pointer<Void>, Pointer<Pointer<Void>>)>();
    final iidClient = Guid.alloc(_iidAudioClient);
    final pCli = malloc<Pointer<Void>>();
    _hr('Activate', activate(device, iidClient, 1, nullptr, pCli));
    malloc.free(iidClient);
    client = pCli.value;
    _comHeld.add('client');
    malloc.free(pCli);
    dbgLog('Activate(IAudioClient) ok');

    // IAudioClient::GetMixFormat
    final getMixFormatFn = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>)>>(client, 8)
        .asFunction<int Function(Pointer<Void>, Pointer<Pointer<Void>>)>();
    final pFmt = malloc<Pointer<Void>>();
    _hr('GetMixFormat', getMixFormatFn(client, pFmt));
    final deviceMix = WavFormatEx.read(pFmt.value);
    dbgLog('mix: tag=0x${deviceMix.formatTag.toRadixString(16)} '
        'ch=${deviceMix.channels} rate=${deviceMix.sampleRate} '
        'bits=${deviceMix.bitsPerSample} float=${deviceMix.isFloat}');

    // Initialize(shared=0, flags=0, 20ms, periodicity=0, mixFormat, NULL)
    final initializeFn = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Int32, Uint32, Int64, Int64,
                Pointer<Void>, Pointer<Void>)>>(client, 3)
        .asFunction<int Function(Pointer<Void>, int, int, int, int,
            Pointer<Void>, Pointer<Void>)>();

    // 若 config.sampleRate 指定了与设备原生不同的速率，就按该速率请求 shared
    // 格式（config.sampleRate 此前从不被消费，引擎实际一直跟着设备走）。
    // 这不只是"配置生效"：引擎混响（vendor Progenitor2 / MC FDN）的
    // 延迟线长度按 fs 标定，在 44.1k/96k 设备上混响音调与延迟都会偏。
    Pointer<Void> fmtPtr = pFmt.value;
    Pointer<Uint8>? customFmt;
    var requestedRateApplied = false;
    if (requestedSampleRate != null &&
        requestedSampleRate > 0 &&
        requestedSampleRate != deviceMix.sampleRate) {
      customFmt = deviceMix.cloneWithRate(requestedSampleRate);
      fmtPtr = customFmt.cast<Void>();
      requestedRateApplied = true;
    }

    var hrInit = initializeFn(client, 0, 0, _kSharedBuffer100Ns, 0, fmtPtr, nullptr);
    if (hrInit != 0 && requestedRateApplied) {
      // 设备不接受该格式（部分声卡/驱动会拒），退回设备原生混音格式
      dbgLog('Initialize(rate=$requestedSampleRate) rejected '
          'hr=0x${(hrInit & 0xFFFFFFFF).toRadixString(16)} — fallback to device mix');
      final rejected = customFmt!;
      customFmt = null;
      requestedRateApplied = false;
      fmtPtr = pFmt.value;
      hrInit = initializeFn(client, 0, 0, _kSharedBuffer100Ns, 0, fmtPtr, nullptr);
      malloc.free(rejected);
    }
    // mix 必须反映**实际协商到的**格式，后续 write 的位深换算依赖它
    if (requestedRateApplied) {
      mix = WavFormatEx.read(customFmt!.cast<Void>());
      dbgLog('negotiated format: rate=${mix.sampleRate} '
          '(device native ${deviceMix.sampleRate})');
    } else {
      mix = deviceMix;
    }
    dbgLog('Initialize hr=0x${(hrInit & 0xFFFFFFFF).toRadixString(16)}');
    _hr('Initialize', hrInit);
    if (customFmt != null) malloc.free(customFmt);
    coTaskMemFree(pFmt.value);
    malloc.free(pFmt);

    // GetBufferSize
    final getBufferSizeFn = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Pointer<Uint32>)>>(client, 4)
        .asFunction<int Function(Pointer<Void>, Pointer<Uint32>)>();
    final pBuf = malloc<Uint32>();
    _hr('GetBufferSize', getBufferSizeFn(client, pBuf));
    bufferFrames = pBuf.value;
    malloc.free(pBuf);
    dbgLog('bufferFrames=$bufferFrames');

    // GetService(IID_IAudioRenderClient)
    final getServiceFn = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Pointer<Guid>,
                Pointer<Pointer<Void>>)>>(client, 14)
        .asFunction<int Function(Pointer<Void>, Pointer<Guid>,
            Pointer<Pointer<Void>>)>();
    final iidRc = Guid.alloc(_iidAudioRenderClient);
    final pRc = malloc<Pointer<Void>>();
    _hr('GetService', getServiceFn(client, iidRc, pRc));
    malloc.free(iidRc);
    renderClient = pRc.value;
    _comHeld.add('renderClient');
    malloc.free(pRc);
    dbgLog('GetService(IAudioRenderClient) ok — init done');

    // 渲染热路径方法：绑定到字段（client/renderClient 此时均已就绪）
    getCurrentPadding = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Pointer<Uint32>)>>(client, 6)
        .asFunction<int Function(Pointer<Void>, Pointer<Uint32>)>();
    getBufferFn = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Int32,
                Pointer<Pointer<Uint8>>)>>(renderClient, 3)
        .asFunction<
            int Function(Pointer<Void>, int, Pointer<Pointer<Uint8>>)>();
    releaseBufferFn = _vt<NativeFunction<
            Int32 Function(Pointer<Void>, Int32, Uint32)>>(renderClient, 4)
        .asFunction<int Function(Pointer<Void>, int, int)>();
    startFn = _vt<NativeFunction<Int32 Function(Pointer<Void>)>>(client, 10)
        .asFunction<int Function(Pointer<Void>)>();
    stopFn = _vt<NativeFunction<Int32 Function(Pointer<Void>)>>(client, 11)
        .asFunction<int Function(Pointer<Void>)>();
  }

  @override
  int currentPadding() {
    final p = malloc<Uint32>();
    // R9（2026-12-06 审查）：_hr 失败会 throw，原实现把 free 放在其后，
    // 设备失效导致反复失败时每次泄漏一个小指针。try/finally 才能保证释放。
    try {
      _hr('GetCurrentPadding', getCurrentPadding(client, p));
      return p.value;
    } finally {
      malloc.free(p);
    }
  }

  Pointer<Float> _getBuffer(int frames) {
    final p = malloc<Pointer<Uint8>>();
    try {
      _hr('GetBuffer', getBufferFn(renderClient, frames, p));
      return p.value.cast<Float>();
    } finally {
      malloc.free(p);
    }
  }

  void _releaseBuffer(int frames) {
    _hr('ReleaseBuffer', releaseBufferFn(renderClient, frames, 0));
  }

  @override
  void write(Float32List src, {required int frames, int srcCh = 2}) {
    // R9：GetBuffer 成功后必须无条件交还缓冲——原实现只看正常路径，
    // _writeToDevice 抛错就不 release，端点缓冲被占住，后续 GetBuffer
    // 报 AUDCLNT_E_OUT_OF_ORDER，直到输出实例重建。GetBuffer 自身失败
    // 时没有可还的缓冲，异常直接从 _getBuffer 冒出，不会 double-release。
    final devOut = _getBuffer(frames);
    try {
      _writeToDevice(mix, devOut, frames, mix.channels, src, srcCh: srcCh);
    } finally {
      _releaseBuffer(frames);
    }
  }

  /// `IAudioClient::Stop` 返回 AUDCLNT_E_DEVICE_INVALIDATED（0x88890004）时
  /// 端点已消失，客户端**不可能**再出声 —— 视为"已静音"，不算失败。
  /// 不加这条的话，换设备后每次切后端都会被判成"停不下来"而拒绝切换。
  static const int _kAudclntEDeviceInvalidated = 0x88890004;

  /// D4-a：Start 的 HRESULT 必须检查——失败却把 `started` 置真，上层会以为
  /// 有声。
  @override
  void start() {
    _hr('Start', startFn(client));
    started = true;
  }

  /// D4-a：Stop 的 HRESULT 必须检查，且失败时**保持** `started=true`
  /// （状态如实）。原实现丢弃返回值并无条件清零，导致"停不下来"和"已停"
  /// 对上层完全等价 → 上层继续启动第二个后端 → 两路同时出声（真实双声）。
  ///
  /// 失败抛 StateError，调用方负责决定是回滚还是降级（切换路径见
  /// `backend_switch.dart` 的 runHandover）。
  @override
  void stop() {
    if (!started) return;
    final hr = stopFn(client);
    if (hr < 0 && (hr & 0xFFFFFFFF) != _kAudclntEDeviceInvalidated) {
      _hr('Stop', hr); // 抛；started 保持 true
    }
    started = false;
  }

  /// FAIL 日志采样：异常照抛（上层计数/恢复语义不变），日志行
  /// 只记前 5 次、之后每 200 次 1 次——端点死亡时泵 20ms 一轮
  /// 重试，无采样即日志洪水（真机报告 2026-11-09）。
  /// 实例级而非 static（细审 R-B 低 5）：static 计数跨实例/
  /// 跨会话共享，第一个端点死亡吃满 head 后，换端点/新会话
  /// 的 FAIL 首现也被采样吞掉、排障首证据缺失。
  final ThrottledLog _failLog = ThrottledLog('wasapi-fail', head: 5, every: 200);

  void _hr(String what, int hr) {
    if (hr < 0) {
      if (_failLog.shouldLog) {
        dbgLog('WASAPI FAIL $what hr=0x${(hr & 0xFFFFFFFF).toRadixString(16)}');
      }
      throw StateError('WASAPI $what failed hr=0x${(hr & 0xFFFFFFFF).toRadixString(16)}'
          '${endpointName.isNotEmpty ? " (endpoint: $endpointName)" : ""}');
    }
  }
}
