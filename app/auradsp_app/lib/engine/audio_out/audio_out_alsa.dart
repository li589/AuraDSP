// audio_out_alsa.dart —— Linux ALSA 直连设备输出（专家模式）。
//
// 依据：ADR-012 D-6 二期立项（2026-11-02）——ALSA 直连作为低延迟
// 专家模式与 PulseAudio 并存，由设置项 linuxAudioBackend 选择，
// 默认仍为 PulseAudio。本实现直接对 libasound 的 PCM 设备
// （hw:/plughw:/default 等）做阻塞交错读写：
//
//   - period 目标 256 帧（48k ≈ 5.3ms）、buffer 为 4 个 period，
//     相比 PA simple 的 tlength 2048（≈43ms）显著降低输出延迟；
//   - currentPadding 用 snd_pcm_delay（设备真实排队帧数，上限即
//     buffer 大小，不存在 PA 那种设备侧延迟虚高问题，不需钳制
//     ——只做 [0, bufferFrames] 卫生夹取）；
//   - write 循环 writei 直至整块写完；欠载（-EPIPE）走 prepare
//     自恢复并计数（日志节流），其余错误抛 StateError 交 isolate
//     降级通道（与 PA/WASAPI 同口径：无声不红屏）；
//   - stop 用 snd_pcm_drop 立即丢弃排队音频（真的静音，同 PA 的
//     flush 口径）；drop 失败保持 started=true 并抛错（D4-a）。
//
// 已知边界（专家模式语义，设置页有注记）：
//   - 设备在 init 时定死，无热插拔跟随（ALSA 无设备事件）；
//   - PipeWire 系统上 hw: 设备可能被会话管理器占用（open 失败
//     会以 EBUSY 文案明确呈现，不做静默回退——专家模式要的就是
//     确定性，失败原因必须可见）。
import '../../core/error_sink.dart';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../debug_log.dart';
import 'alsa_ffi.dart';
import 'audio_out.dart';

class AlsaAudioOut implements AudioOut {
  AlsaAudioOut({required String device, this.requestedChannels = 2})
      : _device = resolveAlsaDevice(device);

  @override
  bool get supportsInvalidationReinit => false;

  /// 目标 period 帧数：256 @48k ≈ 5.3ms。buffer 取 4 period。
  static const int targetPeriodFrames = 256;

  final String _device;

  /// 协商起点声道数（2/4/6/8）：由状态层能力宽传入，失败逐级回退到 2。
  final int requestedChannels;

  AlsaLib? _lib;
  Pointer<Void> _pcm = nullptr;
  int _format = alsaFormatFloatLe;
  Pointer<Uint8>? _stage;
  int _stageFrames = 0;
  int _xrunCount = 0;

  @override
  bool started = false;

  int _sampleRate = 0;
  @override
  int get sampleRate => _sampleRate;

  /// 协商到的声道数（2026-12-08：原先恒 2，7.1 文件在 hw 多声道卡上
  /// 被折成前两声道）。取值来自 alsaOpenNegotiated 的回退链结果。
  int _channels = 2;
  @override
  int get channels => _channels;

  int _bufferFrames = 0;
  @override
  int get bufferFrames => _bufferFrames;

  int get xrunCount => _xrunCount;
  String get device => _device;

  /// 每采样字节数：float32 = 4、s16 = 2。此前直接给「每帧字节数」
  /// 且隐含按 2 声道折算（float 8 / s16 4），多声道协商后会整体错位，
  /// 故拆成 sample×channels 两段。
  int get _bytesPerSample => _format == alsaFormatFloatLe ? 4 : 2;
  int get _bytesPerFrame => _bytesPerSample * _channels;

  @override
  void init({int? requestedSampleRate}) {
    if (_pcm != nullptr) return; // 重复 init 幂等（同 PA/WASAPI）
    final lib = _lib ??= AlsaLib.load();
    final rate = (requestedSampleRate != null && requestedSampleRate > 0)
        ? requestedSampleRate
        : 48000;
    dbgLog('ALSA init: begin device=$_device rate=$rate');
    final neg = alsaOpenNegotiated(
      lib,
      device: _device,
      stream: alsaStreamPlayback,
      requestedRate: rate,
      wantPeriod: targetPeriodFrames,
      formatPreference: const [alsaFormatFloatLe, alsaFormatS16Le],
      requestedChannels: requestedChannels,
    );
    _pcm = neg.pcm;
    _format = neg.format;
    _sampleRate = neg.rate;
    _channels = neg.channels;
    _bufferFrames = neg.buffer;
    final prc = lib.prepare(_pcm);
    if (prc < 0) {
      // APP1-78：prepare 失败关闭 PCM 并清状态再抛——否则句柄
      // 泄漏致 EBUSY，输出侧重试 init 还假成功。
      final msg = lib.errorText(prc);
      lib.close(_pcm);
      _pcm = nullptr;
      throw StateError('snd_pcm_prepare($_device): $msg');
    }
    dbgLog('ALSA init: open device=$_device rate=${neg.rate} '
        'ch=${neg.channels} '
        'period=${neg.period} buffer=${neg.buffer} '
        'format=${_format == alsaFormatFloatLe ? "float32" : "s16"}');
  }

  @override
  int currentPadding() {
    final lib = _lib;
    if (lib == null || _pcm == nullptr) return 0;
    final pDelay = malloc<Int64>();
    try {
      final rc = lib.delay(_pcm, pDelay);
      if (rc < 0) return 0;
      final frames = pDelay.value;
      if (frames < 0) return 0;
      return frames > _bufferFrames ? _bufferFrames : frames;
    } finally {
      malloc.free(pDelay);
    }
  }

  @override
  void write(Float32List src, {required int frames, int srcCh = 2}) {
    final lib = _lib;
    if (lib == null || _pcm == nullptr) {
      throw StateError('AlsaAudioOut.write before init');
    }
    if (frames <= 0) return;
    final outCh = _channels;
    final needSamples = frames * outCh;
    if (_stage == null || _stageFrames < frames) {
      if (_stage != null) malloc.free(_stage!);
      _stage = malloc<Uint8>(frames * _bytesPerFrame);
      _stageFrames = frames;
    }
    final stage = _stage!;
    // 按协商格式落轨：float32 直拷贝 / s16 做 [-1,1] 钳位量化。
    // 声道布局（2026-12-08）：
    //   源宽==设备宽 → 整块直拷（多声道直出）；
    //   设备 2ch   → 多声道下混取 FL/FR（设备兜不住的诚实降级）；
    //   设备宽 > 源 → FL/FR 落前两声道、其余补零（不复制成立体声，
    //                免成伪环绕）。
    if (_format == alsaFormatFloatLe) {
      final f = stage.cast<Float>();
      if (srcCh == outCh) {
        if (outCh == 8) {
          // LNX-REV-04：引擎 8ch 序 SL/SR 在第 5/6 声道，ALSA
          // 设备序 BL/BR 在第 5/6 声道——等宽直拷须置换后四路：
          // out[4,5]=src[6,7]（BL/BR）、out[6,7]=src[4,5]（SL/SR）。
          final n = needSamples <= src.length ? frames : src.length ~/ 8;
          for (var i = 0; i < n; i++) {
            final b = i * 8;
            f[b] = src[b];
            f[b + 1] = src[b + 1];
            f[b + 2] = src[b + 2];
            f[b + 3] = src[b + 3];
            f[b + 4] = src[b + 6];
            f[b + 5] = src[b + 7];
            f[b + 6] = src[b + 4];
            f[b + 7] = src[b + 5];
          }
        } else {
          for (var i = 0; i < needSamples && i < src.length; i++) {
            f[i] = src[i];
          }
        }
      } else if (outCh == 2) {
        if (srcCh == 1) {
          for (var i = 0; i < frames; i++) {
            f[i * 2] = src[i];
            f[i * 2 + 1] = src[i];
          }
        } else {
          for (var i = 0; i < frames; i++) {
            f[i * 2] = src[i * srcCh];
            f[i * 2 + 1] = src[i * srcCh + 1];
          }
        }
      } else {
        for (var i = 0; i < frames; i++) {
          f[i * outCh] = src[i * srcCh];
          f[i * outCh + 1] =
              srcCh > 1 ? src[i * srcCh + 1] : src[i * srcCh];
          for (var c = 2; c < outCh; c++) {
            f[i * outCh + c] = 0;
          }
        }
      }
    } else {
      final s = stage.cast<Int16>();
      double q(double v) => v < -1.0 ? -1.0 : (v > 1.0 ? 1.0 : v);
      void put(int idx, double v) => s[idx] = (q(v) * 32767.0).round();
      if (srcCh == outCh) {
        if (outCh == 8) {
          // LNX-REV-04：同 float 分支的 8ch 置换（SL/SR ↔ BL/BR）。
          final n = needSamples <= src.length ? frames : src.length ~/ 8;
          for (var i = 0; i < n; i++) {
            final b = i * 8;
            put(b, src[b]);
            put(b + 1, src[b + 1]);
            put(b + 2, src[b + 2]);
            put(b + 3, src[b + 3]);
            put(b + 4, src[b + 6]);
            put(b + 5, src[b + 7]);
            put(b + 6, src[b + 4]);
            put(b + 7, src[b + 5]);
          }
        } else {
          for (var i = 0; i < needSamples && i < src.length; i++) {
            put(i, src[i]);
          }
        }
      } else if (outCh == 2) {
        if (srcCh == 1) {
          for (var i = 0; i < frames; i++) {
            put(i * 2, src[i]);
            put(i * 2 + 1, src[i]);
          }
        } else {
          for (var i = 0; i < frames; i++) {
            put(i * 2, src[i * srcCh]);
            put(i * 2 + 1, src[i * srcCh + 1]);
          }
        }
      } else {
        for (var i = 0; i < frames; i++) {
          put(i * outCh, src[i * srcCh]);
          put(i * outCh + 1,
              srcCh > 1 ? src[i * srcCh + 1] : src[i * srcCh]);
          for (var c = 2; c < outCh; c++) {
            put(i * outCh + c, 0);
          }
        }
      }
    }
    var offset = 0;
    var stalls = 0;
    while (offset < frames) {
      // Pointer 算术：按字节地址偏移重建（dart:ffi 无指针偏移
      // 运算符的通用形式）。
      final w = lib.writei(
          _pcm,
          Pointer<Void>.fromAddress(stage.address + offset * _bytesPerFrame),
          frames - offset);
      if (w > 0) {
        offset += w;
        stalls = 0;
        continue;
      }
      if (w == 0 || w == alsaErrPipe) {
        // 无进展（0 写或欠载恢复）：计数设上限，设备异常时不让
        // 本次 write 无限空转（打磨一期，alsaMaxStalledRetries）。
        if (++stalls > alsaMaxStalledRetries) {
          throw StateError('snd_pcm_writei($_device) stalled: '
              'no progress after $alsaMaxStalledRetries recoveries');
        }
        if (w == 0) continue;
      }
      if (w == alsaErrPipe) {
        // 欠载：prepare 后续写本块剩余部分（数据不丢，只补静默缺口
        // 由设备侧承担）。计数 + 节流日志。
        _xrunCount++;
        if (_xrunCount == 1 || _xrunCount % 100 == 0) {
          dbgLog('ALSA xrun (playback) count=$_xrunCount');
        }
        final prc = lib.prepare(_pcm);
        if (prc < 0) {
          throw StateError(
              'snd_pcm_prepare after xrun: ${lib.errorText(prc)}');
        }
        continue;
      }
      throw StateError('snd_pcm_writei failed: ${lib.errorText(w)}');
    }
  }

  @override
  void start() {
    if (_pcm == nullptr) {
      throw StateError('AlsaAudioOut.start before init');
    }
    started = true;
    dbgLog('ALSA start padding=${currentPadding()} buffer=$_bufferFrames');
  }

  @override
  void stop() {
    if (!started) return;
    final lib = _lib!;
    final rc = lib.drop(_pcm);
    if (rc < 0) {
      throw StateError('snd_pcm_drop failed: ${lib.errorText(rc)}');
    }
    started = false;
    dbgLog('ALSA stop (dropped)');
  }

  /// 释放 PCM 与暂存缓冲（isolate 退出时可选调用）。
  void dispose() {
    if (_pcm != nullptr && _lib != null) {
      try {
        _lib!.drop(_pcm);
      } catch (e, st) {
        // swallow: 释放路径尽力而为。
        swallow(e, st);
      }
      _lib!.close(_pcm);
      _pcm = nullptr;
    }
    if (_stage != null) {
      malloc.free(_stage!);
      _stage = null;
      _stageFrames = 0;
    }
    started = false;
  }
}
