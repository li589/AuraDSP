// engine_connect_retry.dart — APP1-85：音频 isolate 连接看门狗策略。
//
// 连接超时 10 s；失败后按 2 s / 4 s / 8 s 退避重试 3 次；仍失败转 fatal。
// 纯 Dart，便于单测；计时器与状态切换由 AppModel 负责。
class EngineConnectRetry {
  static const Duration timeout = Duration(seconds: 10);
  static const List<Duration> retryDelays = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
  ];

  int _attempts = 0;

  int get attempts => _attempts;

  bool get exhausted => _attempts >= retryDelays.length;

  Duration? nextDelay() {
    if (exhausted) return null;
    return retryDelays[_attempts++];
  }

  void reset() {
    _attempts = 0;
  }
}
