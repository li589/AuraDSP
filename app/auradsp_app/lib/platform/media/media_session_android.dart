// media_session_android.dart — MediaSessionPort 的 Android 实现（2026-12-04）。
//
// Android 的「当前播放曲目」只能从 MediaSessionManager 读取；普通应用
// 需要用户授予「通知使用权」（enabled notification listener）。原生侧
// MediaSessionBridge 每秒返回一次快照（曲目/时长/播放态/外推位置），
// Dart 侧封装成与 Windows SMTC / Linux MPRIS 相同的流。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/error_sink.dart';
import '../../core/media_track.dart';
import '../platform_profile.dart';
import '../port/media_session.dart';

final class AndroidMediaSession implements MediaSessionPort {
  const AndroidMediaSession();

  @override
  bool get supported => PlatformProfile.isAndroid;

  @override
  MediaSessionProvider create() => AndroidMediaSessionProvider();
}

final class AndroidMediaSessionProvider
    implements MediaSessionProvider, MediaSessionPermission {
  static const MethodChannel _channel =
      MethodChannel('com.auradsp/mediasession');

  final StreamController<MediaTrackMetadata> _controller =
      StreamController<MediaTrackMetadata>.broadcast();

  /// 首次轮询前保持 true：避免歌词层首帧闪出「授予通知使用权」。
  final ValueNotifier<bool> _permission = ValueNotifier<bool>(true);

  Timer? _timer;
  bool _running = false;

  /// 轮询代际：start/stop 后丢弃旧请求的返回。
  int _pollGen = 0;

  @override
  Stream<MediaTrackMetadata> get trackStream => _controller.stream;

  @override
  bool get needsPermission => true;

  @override
  ValueListenable<bool> get permissionGranted => _permission;

  @override
  void start() {
    if (_running) return;
    _running = true;
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  Future<void> _poll() async {
    final gen = ++_pollGen;
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('status');
      if (!_running || gen != _pollGen || _controller.isClosed) return;
      final granted = map?['granted'] == true;
      if (_permission.value != granted) _permission.value = granted;
      if (!granted) {
        _emit(MediaTrackMetadata.empty);
        return;
      }
      final title = (map?['title'] as String?)?.trim() ?? '';
      final artist = (map?['artist'] as String?)?.trim() ?? '';
      final album = (map?['album'] as String?)?.trim() ?? '';
      if (title.isEmpty && artist.isEmpty) {
        _emit(MediaTrackMetadata.empty);
        return;
      }
      _emit(MediaTrackMetadata(
        title: title,
        artist: artist,
        album: album,
        duration: Duration(
          milliseconds: (map?['duration'] as num?)?.toInt() ?? 0,
        ),
        position: Duration(
          milliseconds: (map?['position'] as num?)?.toInt() ?? 0,
        ),
        isPlaying: map?['playing'] == true,
      ));
    } catch (e, st) {
      swallow(e, st);
    }
  }

  void _emit(MediaTrackMetadata track) {
    if (!_controller.isClosed) _controller.add(track);
  }

  @override
  Future<void> openPermissionSettings() async {
    try {
      await _channel.invokeMethod<void>('openSettings');
    } catch (e, st) {
      swallow(e, st);
    }
    // 授权页返回后由定时器接管；这里补一次，缩短空窗。
    unawaited(_poll());
  }

  @override
  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    if (!_controller.isClosed) _controller.close();
    _permission.dispose();
  }
}
