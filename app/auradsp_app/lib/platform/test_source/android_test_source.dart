// android_test_source.dart — TestSourcePort 的 Android 实现。
//
// 原生侧（TestSourcePlayer.kt）：
//   - 波形：AudioTrack（USAGE_MEDIA）+ 实时合成 sine/square/triangle/pink；
//   - 文件：MediaPlayer（wav/mp3 等系统解码器支持格式）；
//   - 直通播放，不经过本地引擎（Android 本地引擎没有输出设备）。
import 'package:flutter/services.dart';

import '../../core/error_sink.dart';
import '../platform_profile.dart';
import '../port/test_source.dart';

final class AndroidTestSource implements TestSourcePort {
  static const MethodChannel _channel = MethodChannel('com.auradsp/testsource');

  @override
  bool get supported => PlatformProfile.isAndroid;

  Future<String?> _invoke(String method, [Map<String, Object?>? args]) async {
    try {
      final r = await _channel.invokeMethod<Object?>(method, args);
      if (r is Map && r['error'] is String) return r['error'] as String;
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
      _invoke('startTone', {'shape': shape, 'freq': freq, 'sweep': sweep});

  @override
  Future<String?> updateTone({
    required String shape,
    required double freq,
    required bool sweep,
  }) =>
      _invoke('updateTone', {'shape': shape, 'freq': freq, 'sweep': sweep});

  @override
  Future<String?> startFile(String path) =>
      _invoke('startFile', {'path': path});

  @override
  Future<void> setPaused(bool paused) async {
    await _invoke(paused ? 'pause' : 'resume');
  }

  @override
  Future<void> seek(double ratio) async {
    await _invoke('seek', {'ratio': ratio.clamp(0.0, 1.0)});
  }

  @override
  Future<void> stop() async {
    await _invoke('stop');
  }

  @override
  Future<TestSourcePlaybackStatus?> status() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('status');
      if (map == null) return null;
      final duration = (map['duration'] as num?)?.toDouble() ?? 0;
      final position = (map['position'] as num?)?.toDouble() ?? 0;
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
