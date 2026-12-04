// audio_out_linux.dart —— Linux PulseAudio 设备输出（simple API / FFI 直绑）。
//
// 方案：ADR-012 D-6 —— 一期用 PulseAudio simple API（pa_simple_*），不引入
// 异步 mainloop API；D-5 虚拟模式下输出端即真实设备 sink，捕获端
// （null-sink monitor）随 S5 接入，本文件只负责播放半边。
//
// 与 WASAPI 实现的契约对齐（audio_out.dart 端口）：
//   - init 协商采样率：PulseAudio 服务端按流采样率重采样到设备率，
//     sampleRate 报流采样率（requested ?? 48000），声道固定 2；
//   - currentPadding 以 pa_simple_get_latency 估算在途帧数，并钳制到
//     半缓冲（服务端把设备侧缓冲计入延迟，真机读数可远超本地
//     tlength；不钳制会让泵的 avail 恒为负、永不写入 → 无声）；
//   - write 阻塞至数据被服务端接收 —— 即泵的节流点（与 WASAPI 轮询推
//     模型等价：padding 保守时不会长阻塞）；
//   - 失败一律抛 StateError（pa_strerror 文案），由 audio_isolate 的
//     降级通道兜底（引擎照跑、无声不红屏），与 WASAPI 的 _hr 风格一致；
//   - stop 用 pa_simple_flush 丢弃在途音频（真的静音），失败保持
//     started=true 并抛错（同 WASAPI D4-a 口径，防双路出声）。
//
// FFI 说明：libpulse-simple 只在 init 时打开（构造零副作用），结构体与
// 函数原型在 pulse_simple_ffi.dart 单源定义；pa_strerror 在 libpulse
// 中，单独打开。
import '../../core/error_sink.dart';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../debug_log.dart';
import '../native_library_loader.dart';
import 'audio_out.dart';
import 'pulse_simple_ffi.dart';

class _PulseLib {
  _PulseLib._(this._simple, this._pulse);

  final DynamicLibrary _simple;
  final DynamicLibrary _pulse;

  late final _new =
      _simple.lookupFunction<PaSimpleNewNative, PaSimpleNewDart>(
          'pa_simple_new');
  late final _write =
      _simple.lookupFunction<PaSimpleWriteNative, PaSimpleIoDart>(
          'pa_simple_write');
  late final _drain =
      _simple.lookupFunction<PaSimpleUnaryNative, PaSimpleUnaryDart>(
          'pa_simple_drain');
  late final _flush =
      _simple.lookupFunction<PaSimpleUnaryNative, PaSimpleUnaryDart>(
          'pa_simple_flush');
  late final _free =
      _simple.lookupFunction<PaSimpleFreeNative, void Function(Pointer<Void>)>(
          'pa_simple_free');
  late final _getLatency =
      _simple.lookupFunction<PaSimpleGetLatencyNative,
          int Function(Pointer<Void>, Pointer<Int32>)>('pa_simple_get_latency');
  late final _strerror =
      _pulse.lookupFunction<PaStrerrorNative, Pointer<Utf8> Function(int)>(
          'pa_strerror');

  static _PulseLib load() {
    return _PulseLib._(
      NativeLibraryLoader.openFirst(
          const ['libpulse-simple.so.0', 'libpulse-simple.so'],
          what: 'PulseAudio library'),
      NativeLibraryLoader.openFirst(const ['libpulse.so.0', 'libpulse.so'],
          what: 'PulseAudio library'),
    );
  }

  String errorText(int code) {
    try {
      return _strerror(code).toDartString();
    } catch (e, st) {
      swallow(e, st);
      return 'pa error $code';
    }
  }
}

/* ---------------- 实现 ---------------- */

class PulseAudioOut implements AudioOut {
  /// 目标缓冲帧数（tlength）：2048 帧 @48k ≈ 43ms。与 WASAPI 的 20ms
  /// 相比偏大，是 simple API 阻塞写模型的稳妥值；低延迟调优留 S5。
  static const int targetBufferFrames = 2048;

  _PulseLib? _lib;
  Pointer<Void> _stream = nullptr;
  Pointer<Float>? _stage;
  int _stageFrames = 0;

  @override
  bool started = false;

  @override
  bool get supportsInvalidationReinit => false;

  int _sampleRate = 0;
  @override
  int get sampleRate => _sampleRate;

  @override
  int get channels => 2;

  int _bufferFrames = 0;
  @override
  int get bufferFrames => _bufferFrames;

  @override
  void init({int? requestedSampleRate}) {
    if (_stream != nullptr) return; // 重复 init 幂等（同 WASAPI 字段复用）
    final lib = _lib ??= _PulseLib.load();
    final rate = (requestedSampleRate != null && requestedSampleRate > 0)
        ? requestedSampleRate
        : 48000;
    dbgLog('PULSE init: begin rate=$rate');
    final spec = malloc<PaSampleSpec>();
    spec.ref.format = paSampleFloat32Le;
    spec.ref.rate = rate;
    spec.ref.channels = 2;
    final attr = malloc<PaBufferAttr>();
    attr.ref.maxlength = 0xFFFFFFFF; // -1：服务端默认
    attr.ref.tlength = targetBufferFrames * 2 * 4; // frames * ch * sizeof(f32)
    attr.ref.prebuf = 0xFFFFFFFF;
    attr.ref.minreq = 0xFFFFFFFF;
    attr.ref.fragsize = 0xFFFFFFFF;
    final name = 'AuraDSP'.toNativeUtf8();
    final streamName = 'Audio Effects'.toNativeUtf8();
    final pErr = malloc<Int32>();
    try {
      final s = lib._new(nullptr, name, paStreamPlayback, nullptr,
          streamName, spec, nullptr, attr, pErr);
      if (s == nullptr) {
        throw StateError(
            'pa_simple_new failed: ${lib.errorText(pErr.value)}');
      }
      _stream = s;
    } finally {
      malloc.free(spec);
      malloc.free(attr);
      malloc.free(name);
      malloc.free(streamName);
      malloc.free(pErr);
    }
    _sampleRate = rate;
    _bufferFrames = targetBufferFrames;
    dbgLog('PULSE init: stream open rate=$rate bufferFrames=$_bufferFrames');
  }

  @override
  int currentPadding() {
    final lib = _lib;
    if (lib == null || _stream == nullptr || _sampleRate <= 0) return 0;
    final pErr = malloc<Int32>();
    try {
      final usec = lib._getLatency(_stream, pErr);
      // PA 错误码为正（PA_OK=0），失败时读数本身亦为 0——以 != 0 判错。
      if (pErr.value != 0) return 0;
      final frames = (usec * _sampleRate) ~/ paUsecPerSec;
      // 真机实测（Ubuntu 24.04 + PipeWire 兼容层）：实体 sink 的
      // pa_simple_get_latency 会把设备侧缓冲计入，读数（约 10.4k 帧 @48k）
      // 远超本流 tlength（targetBufferFrames=2048）——若直接拿它当「客户端
      // 在途量」做 bufferFrames - padding，avail 恒为负 → 泵永不写 → 无声。
      // simple API 的 write 本身是阻塞节流点，故把 padding 钳到半缓冲：
      // 保留队列感知，同时保证每轮至少可写半缓冲，不会被设备延迟饿死。
      final half = _bufferFrames ~/ 2;
      // 负值守卫（边界审查 2026-11-02，与 ALSA 侧对齐）：usec 是
      // uint64，异常服务器给出 ≥2^63 的读数时经 FFI 落到 Dart 即
      // 为负，乘采样率亦可溢出回绕为负；负 padding 会让泵按超过
      // 缓冲的 avail 多写、延迟失控——下限收敛到 0。
      if (frames < 0) return 0;
      return frames > half ? half : frames;
    } finally {
      malloc.free(pErr);
    }
  }

  @override
  void write(Float32List src, {required int frames, int srcCh = 2}) {
    final lib = _lib;
    if (lib == null || _stream == nullptr) {
      throw StateError('PulseAudioOut.write before init');
    }
    if (frames <= 0) return;
    if (_stage == null || _stageFrames < frames) {
      if (_stage != null) malloc.free(_stage!);
      _stage = malloc<Float>(frames * 2);
      _stageFrames = frames;
    }
    final stage = _stage!;
    if (srcCh == 2) {
      for (var i = 0; i < frames * 2; i++) {
        stage[i] = src[i];
      }
    } else if (srcCh == 1) {
      for (var i = 0; i < frames; i++) {
        stage[i * 2] = src[i];
        stage[i * 2 + 1] = src[i];
      }
    } else {
      // 多声道只取前两声道（与引擎立体声主链口径一致；多声道设备泵
      // 在 Windows 走桥链路，Linux 多声道留 S5 专项）。
      for (var i = 0; i < frames; i++) {
        stage[i * 2] = src[i * srcCh];
        stage[i * 2 + 1] = src[i * srcCh + 1];
      }
    }
    final pErr = malloc<Int32>();
    try {
      final rc = lib._write(_stream, stage.cast(), frames * 2 * 4, pErr);
      if (rc < 0) {
        throw StateError(
            'pa_simple_write failed: ${lib.errorText(pErr.value)}');
      }
    } finally {
      malloc.free(pErr);
    }
  }

  @override
  void start() {
    if (_stream == nullptr) {
      throw StateError('PulseAudioOut.start before init');
    }
    // simple API 无 start/stop 语义：流在 new 时即运行，start 只置位。
    started = true;
    dbgLog('PULSE start latencyFrames=${currentPadding()} buffer=$_bufferFrames');
  }

  @override
  void stop() {
    if (!started) return;
    final lib = _lib!;
    final pErr = malloc<Int32>();
    try {
      // flush 丢弃已排队未播数据 —— stop 必须真的静音（D4-a 口径）。
      final rc = lib._flush(_stream, pErr);
      if (rc < 0) {
        throw StateError(
            'pa_simple_flush failed: ${lib.errorText(pErr.value)}');
      }
    } finally {
      malloc.free(pErr);
    }
    started = false;
    dbgLog('PULSE stop (flushed)');
  }

  /// 释放流与暂存缓冲（端口之外附加；isolate 退出时可选调用）。
  void dispose() {
    if (_stream != nullptr && _lib != null) {
      try {
        final pErr = malloc<Int32>();
        _lib!._drain(_stream, pErr);
        malloc.free(pErr);
      } catch (e, st) {
        // swallow: 释放路径尽力而为，异常不外抛。
        swallow(e, st);
      }
      _lib!._free(_stream);
      _stream = nullptr;
    }
    if (_stage != null) {
      malloc.free(_stage!);
      _stage = null;
      _stageFrames = 0;
    }
    started = false;
  }
}
