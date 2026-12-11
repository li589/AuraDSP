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
import 'pulse_context.dart';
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

  /// 协商到的设备声道数（2/4/6/8）。Linux 此前恒钉 2（「多声道留 S5
  /// 专项」），实测后果是 7.1 文件被当成立体声设备折回、只有前两声道
  /// 有电平——2026-12-08 vm-linux 实报。现按默认 sink 的真实
  /// channel map 协商：sink 支持 N ch 就开 N ch 流，文件的多声道才能
  /// 真正走引擎多声道路径并被听到。
  ///
  /// 取值来源优先级：显式 [requestedChannels]（状态层已算好的能力值）
  /// > 默认 sink 探测值 > 2。
  int _channels = 2;
  @override
  int get channels => _channels;

  int _bufferFrames = 0;
  @override
  int get bufferFrames => _bufferFrames;

  /// 打开流时是否探测 sink 声道（单测可注入固定值绕过 PA）。
  /// 可变：reopen 时按最新能力宽改写（LNX-REV-01）。
  int? requestedChannels;

  /// 目标 sink 名（null/空 = 跟随系统默认）。可变：reopen 时按
  /// 用户改选改写（LNX-REV-02）。
  String? device;
  PulseAudioOut({this.requestedChannels, this.device});

  /// 归一化到引擎合法集 {2,4,6,8}：PulseAudio 能协商任意 ch，但引擎
  /// `channels.count` 只认这四个值，超出会让钳制器回落到 2。
  static int _norm(int ch) =>
      ch >= 8 ? 8 : (ch >= 6 ? 6 : (ch >= 4 ? 4 : 2));

  @override
  void init({int? requestedSampleRate}) {
    if (_stream != nullptr) return; // 重复 init 幂等（同 WASAPI 字段复用）
    final lib = _lib ??= _PulseLib.load();
    final rate = (requestedSampleRate != null && requestedSampleRate > 0)
        ? requestedSampleRate
        : 48000;
    // 声道协商（APP1-73）：显式能力值优先；显式选定 sink 只查
    // 该 sink 本人；跟随默认不探默认 sink 宽度作能力（默认可能
    // 就是虚拟 sink 本人，量自己宽度污染钳制）——按立体声开流，
    // 引擎宽落定后 followPulseOutputWidth 重开跟随。
    var ch = 2;
    if (requestedChannels != null && requestedChannels! > 0) {
      ch = _norm(requestedChannels!);
    } else if (device != null && device!.trim().isNotEmpty) {
      try {
        final probed =
            PulseContextService().sinkChannelsFor(device!.trim());
        if (probed != null) ch = _norm(probed);
      } catch (e, st) {
        swallow(e, st);
        ch = 2;
      }
    }
    dbgLog('PULSE init: begin rate=$rate ch=$ch');
    final spec = malloc<PaSampleSpec>();
    spec.ref.format = paSampleFloat32Le;
    spec.ref.rate = rate;
    spec.ref.channels = ch;
    final attr = malloc<PaBufferAttr>();
    attr.ref.maxlength = 0xFFFFFFFF; // -1：服务端默认
    attr.ref.tlength = targetBufferFrames * ch * 4; // frames * ch * sizeof(f32)
    attr.ref.prebuf = 0xFFFFFFFF;
    attr.ref.minreq = 0xFFFFFFFF;
    attr.ref.fragsize = 0xFFFFFFFF;
    final name = 'AuraDSP'.toNativeUtf8();
    final streamName = 'Audio Effects'.toNativeUtf8();
    // 设备名：显式 device 优先（专家模式/指定 sink），否则走默认 sink。
    final devStr = device?.trim() ?? '';
    final hasDev = devStr.isNotEmpty;
    final devPtr = hasDev ? devStr.toNativeUtf8() : nullptr;
    // 声道映射显式按引擎序传（LNX-REV-04）：PA 默认 7.1 序与
    // 引擎序在 5–8 位互换（BL/BR ↔ SL/SR），传 nullptr 会让
    // 侧/后环绕互换出声。
    final cmap = malloc<PaChannelMap>();
    fillEngineChannelMap(cmap, ch);
    final pErr = malloc<Int32>();
    try {
      final s = lib._new(nullptr, name, paStreamPlayback, devPtr.cast<Utf8>(),
          streamName, spec, cmap.cast(), attr, pErr);
      if (s == nullptr) {
        throw StateError(
            'pa_simple_new failed: ${lib.errorText(pErr.value)}');
      }
      _stream = s;
    } finally {
      malloc.free(spec);
      malloc.free(attr);
      malloc.free(cmap);
      malloc.free(name);
      malloc.free(streamName);
      if (hasDev) malloc.free(devPtr);
      malloc.free(pErr);
    }
    _sampleRate = rate;
    _channels = ch;
    _bufferFrames = targetBufferFrames;
    dbgLog('PULSE init: stream open rate=$rate ch=$ch bufferFrames=$_bufferFrames');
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
    final outCh = _channels;
    final need = frames * outCh;
    if (_stage == null || _stageFrames < frames) {
      if (_stage != null) malloc.free(_stage!);
      _stage = malloc<Float>(need);
      _stageFrames = frames;
    }
    final stage = _stage!;
    if (srcCh == outCh) {
      // 源宽与设备宽一致：整块直拷（多声道直出，不做任何折叠）。
      for (var i = 0; i < need && i < src.length; i++) {
        stage[i] = src[i];
      }
    } else if (outCh == 2) {
      // 设备只有立体声：多声道下混到 L/R（取 FL/FR，其余丢弃）。
      // 这是「设备兜不住」的诚实降级，不是把文件折成 2 声道——
      // 文件的多声道处理仍由引擎按 channels.count 跑。
      if (srcCh == 1) {
        for (var i = 0; i < frames; i++) {
          stage[i * 2] = src[i];
          stage[i * 2 + 1] = src[i];
        }
      } else {
        for (var i = 0; i < frames; i++) {
          stage[i * 2] = src[i * srcCh];
          stage[i * 2 + 1] = src[i * srcCh + 1];
        }
      }
    } else {
      // 设备有多声道但源是立体声：FL/FR 落前两声道，其余补零
      // （环绕静默是正确语义——不复制立体声到环绕，免成伪环绕）。
      for (var i = 0; i < frames; i++) {
        stage[i * outCh] = src[i * srcCh];
        stage[i * outCh + 1] =
            srcCh > 1 ? src[i * srcCh + 1] : src[i * srcCh];
        for (var c = 2; c < outCh; c++) {
          stage[i * outCh + c] = 0;
        }
      }
    }
    final pErr = malloc<Int32>();
    try {
      final rc = lib._write(_stream, stage.cast(), need * 4, pErr);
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

  /// 关流并按新参数重开（LNX-REV-01/05/02）。
  ///
  /// pa_simple 流在打开时静态绑定当时的默认 sink 与协商宽度：
  /// 默认输出设备被切换、或其声道布局被改动后，旧流不会跟随，
  /// 唯有重开能让声音真正落到新 sink / 按新宽度出声（此前状态
  /// 层只重派能力值，泵随即以旧流宽盖回，属显示与实播脱节）。
  /// [channels] 传 null 表示宽度不变（init 按 requestedChannels
  /// 或探测决定）；[device] 传 null 表示目标不变、传空串表示回
  /// 跟随系统默认、传 sink 名表示改绑该 sink。
  ///
  /// 在 isolate 命令处理里调用：pa_simple 的读写均为阻塞 FFI、
  /// 不与泵的 write 交错，故关/开序列无需额外同步。重开失败抛
  /// StateError（init 口径），由调用方记日志后交泵的写错通道
  /// 走既有降级/自愈。
  void reopen({int? channels, String? device}) {
    if (channels != null) {
      requestedChannels = channels > 0 ? channels : null;
    }
    if (device != null) {
      this.device = device.isEmpty ? null : device;
    }
    final wasStarted = started;
    final rate = _sampleRate;
    if (wasStarted) {
      try {
        stop(); // flush 掉旧流排队音频，dispose 的 drain 随即返回
      } catch (e, st) {
        swallow(e, st);
      }
    }
    dispose();
    init(requestedSampleRate: rate > 0 ? rate : null);
    if (wasStarted) start();
    dbgLog('PULSE reopen: rate=$_sampleRate ch=$_channels '
        'dev=${this.device ?? '<default>'}');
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
