// android_test_source.dart — TestSourcePort 的 Android 实现。
//
// 原生侧（TestSourcePlayer.kt）：
//   - 波形：AudioTrack（USAGE_MEDIA）+ 实时合成 sine/square/triangle/pink；
//   - 文件：MediaPlayer（wav/mp3 等系统解码器支持格式）；
//   - 直通播放，不经过本地引擎（Android 本地引擎没有输出设备）。
// APP3-23：尊重原生 ok=false 裁定；参数在通道边界校验
// （shape 白名单、freq 有限并钳制、seek 比例有限）。
import 'package:flutter/services.dart';

import '../../core/error_sink.dart';
import '../platform_profile.dart';
import '../port/test_source.dart';

final class AndroidTestSource implements TestSourcePort {
  AndroidTestSource({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.auradsp/testsource');

  final MethodChannel _channel;

  static const Set<String> _shapes = {'sine', 'square', 'triangle', 'pink'};

  @override
  bool get supported => PlatformProfile.isAndroid;

  static String _shape(String shape) =>
      _shapes.contains(shape) ? shape : 'sine';

  static double _freq(double freq) =>
      freq.isFinite ? freq.clamp(20.0, 20000.0) : 440.0;

  Future<String?> _invoke(String method, [Map<String, Object?>? args]) async {
    try {
      final r = await _channel.invokeMethod<Object?>(method, args);
      if (r is Map) {
        if (r['error'] is String) return r['error'] as String;
        // APP3-23：ok=false 是原生失败裁定，不得当成功吞掉。
        if (r['ok'] == false) return 'failed';
      }
      return null;
    } catch (e, st) {
      swallow(e, st);
      return e is PlatformException ? e.code : 'channel_error';
    }
  }

  @override
  Future<String?> startTone({
    required String shape,
    required double freq,
    required bool sweep,
  }) =>
      _invoke('startTone',
          {'shape': _shape(shape), 'freq': _freq(freq), 'sweep': sweep});

  @override
  Future<String?> updateTone({
    required String shape,
    required double freq,
    required bool sweep,
  }) =>
      _invoke('updateTone',
          {'shape': _shape(shape), 'freq': _freq(freq), 'sweep': sweep});

  @override
  Future<String?> startFile(String path) =>
      _invoke('startFile', {'path': path});

  Future<void> _invokeVoid(String method, [Map<String, Object?>? args]) async {
    final err = await _invoke(method, args);
    if (err != null) {
      // 端口为 void：失败至少留痕，不静默假装成功。
      swallow(StateError('test source $method failed: $err'), StackTrace.current);
    }
  }

  @override
  Future<void> setPaused(bool paused) =>
      _invokeVoid(paused ? 'pause' : 'resume');

  @override
  Future<void> seek(double ratio) => _invokeVoid('seek', {
        'ratio': ratio.isFinite ? ratio.clamp(0.0, 1.0) : 0.0,
      });

  @override
  Future<void> stop() => _invokeVoid('stop');

  @override
  Future<TestSourcePlaybackStatus?> status() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('status');
      if (map == null) return null;
      double sane(Object? v) {
        final d = v is num ? v.toDouble() : 0.0;
        return d.isFinite && d > 0 ? d : 0.0;
      }

      final duration = sane(map['duration']);
      final position = sane(map['position']);
      return TestSourcePlaybackStatus(
        playing: map['playing'] == true,
        ratio: duration > 0 ? (position / duration).clamp(0.0, 1.0) : 0.0,
      );
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }
}
