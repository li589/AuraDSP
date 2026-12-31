/// Android 无 Root 捕获端口实现（M-A3）。
///
/// 分工：MediaProjection 授权必须由 Activity 发起、AudioRecord/AudioTrack 必须
/// 在 Java 侧，所以泵循环在 `AuraForegroundService` 里；本类只负责
/// 「发起/停止/收状态」三件事，不碰音频数据。
///
/// 句柄：Dart 侧 `auradsp_create` 的地址以 int 传过去，Kotlin 每块调一次
/// JNI `nativeProcess(handle, in, out, frames)`。参数下发仍在 Dart 侧，
/// 不存在第二套 DSP 状态。
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../port/audio_capture.dart';

class AndroidAudioCapture implements AudioCapturePort {
  static const MethodChannel _channel = MethodChannel('com.auradsp/capture');

  final StreamController<CaptureStatus> _controller =
      StreamController<CaptureStatus>.broadcast();

  bool _capturing = false;
  String? _error;
  bool _exclusive = false;

  AndroidAudioCapture() {
    // 原生侧主动推：捕获起停、用户撤销投射、泵内异常、独占解除。
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'state') return null;
      final map = (call.arguments as Map?) ?? const {};
      _capturing = map['capturing'] == true;
      _error = map['error'] as String?;
      _exclusive = map['exclusive'] == true;
      _controller.add(CaptureStatus(_capturing, _error, exclusive: _exclusive));
      return null;
    });
  }

  @override
  bool get supported => true;

  @override
  Stream<CaptureStatus> get changes => _controller.stream;

  @override
  Future<bool> canExclusive() async {
    try {
      final ok = await _channel.invokeMethod<bool>('canExclusive');
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<String?> exclusiveOutput() async {
    try {
      return await _channel.invokeMethod<String>('exclusiveOutput');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<CaptureStartResult> start(
    int engineHandle, {
    int frames = 256,
    int sampleRate = 48000,
    String output = 'music',
    bool muteMedia = false,
    List<int> uids = const <int>[],
    bool muteSessions = false,
  }) async {
    if (engineHandle == 0) {
      return const CaptureStartResult(false, 'no_engine');
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('start', {
        'handle': engineHandle,
        'frames': frames,
        'sampleRate': sampleRate,
        'output': output,
        'muteMedia': muteMedia,
        'uids': uids,
        'muteSessions': muteSessions,
      });
      final started = raw?['started'] == true;
      final error = raw?['error'] as String?;
      _capturing = started;
      _error = started ? null : error;
      _exclusive = started && muteMedia;
      return CaptureStartResult(started, error);
    } on PlatformException catch (e) {
      return CaptureStartResult(false, e.message ?? e.code);
    } on MissingPluginException {
      return const CaptureStartResult(false, 'unsupported');
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } on PlatformException {
      // 停止失败不该抛给 UI：捕获态最终以原生推回的 state 为准
    } on MissingPluginException {
      // 同理
    }
    _capturing = false;
    _exclusive = false;
  }

  @override
  Future<CaptureStatus> status() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('status');
      _capturing = raw?['capturing'] == true;
      _error = raw?['error'] as String?;
      _exclusive = raw?['exclusive'] == true;
    } on PlatformException {
      // 拿不到就按未知处理，不谎报
    } on MissingPluginException {
      // 同上
    }
    return CaptureStatus(_capturing, _error, exclusive: _exclusive);
  }
}
