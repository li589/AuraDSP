// test_source.dart — 测试源直通播放端口（Android）。
//
// Android 的本地引擎没有输出设备：测试波形/文件在 isolate 里只生成
// 数据、没有渲染循环，所以听不到。该端口用系统播放器直通试听
// （波形 = AudioTrack 实时合成，文件 = MediaPlayer），不经过本地
// 引擎；Root 经典模式 / 系统全局模式下仍会被系统效果处理。
// 桌面端保持 isolate 本地渲染，使用 Null 实现。

/// 直通播放状态：文件源需要进度回写。
class TestSourcePlaybackStatus {
  /// 是否正在出声。
  final bool playing;

  /// 文件源播放进度（0..1）；波形源恒 0。
  final double ratio;

  const TestSourcePlaybackStatus({required this.playing, required this.ratio});
}

abstract interface class TestSourcePort {
  /// 当前平台是否具备直通播放能力。
  bool get supported;

  /// 起播波形；返回 null = 成功，否则错误短码。
  Future<String?> startTone({
    required String shape,
    required double freq,
    required bool sweep,
  });

  /// 播放中热改波形参数；返回 null = 成功。
  Future<String?> updateTone({
    required String shape,
    required double freq,
    required bool sweep,
  });

  /// 起播本地音频文件；返回 null = 成功。
  Future<String?> startFile(String path);

  Future<void> setPaused(bool paused);

  Future<void> seek(double ratio);

  Future<void> stop();

  /// 播放状态（文件进度）；未在播放时返回 null。
  Future<TestSourcePlaybackStatus?> status();
}
