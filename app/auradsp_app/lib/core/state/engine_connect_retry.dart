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

  /// RV27-A-05：ready 后稳定窗口。ready 后在此窗口内崩溃视为同一次
  /// 连接失败链，退避计数不清零——否则「ready 后随即崩溃」每轮都先
  /// 清零再崩溃，3 次上限永不触发、无限重启。稳定运行满窗口后崩溃
  /// 才视为新故障链，计数重新开始。
  static const Duration stableWindow = Duration(seconds: 60);

  int _attempts = 0;
  DateTime? _readyAt;

  int get attempts => _attempts;

  bool get exhausted => _attempts >= retryDelays.length;

  Duration? nextDelay() {
    if (exhausted) return null;
    return retryDelays[_attempts++];
  }

  /// isolate 到达 ready：只记录时刻，不清零退避计数（RV27-A-05）。
  void noteReady(DateTime now) {
    _readyAt = now;
  }

  /// isolate 在 ready 后退出：ready 持续时间满 [stableWindow] 才清零
  /// 计数；窗口内崩溃保留计数，继续既有退避序列直至耗尽转 fatal。
  void noteExitAfterReady(DateTime now) {
    final readyAt = _readyAt;
    _readyAt = null;
    if (readyAt != null && now.difference(readyAt) >= stableWindow) {
      _attempts = 0;
    }
  }

  void reset() {
    _attempts = 0;
    _readyAt = null;
  }
}
