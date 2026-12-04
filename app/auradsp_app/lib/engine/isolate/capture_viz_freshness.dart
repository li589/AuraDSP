/// 捕获端 viz 新鲜度（Android M-A3，B1 从 audio_isolate.dart 抽取）。
///
/// 捕获泵每 20ms 一轮，而引擎在 Kotlin 线程上 30fps 才产一帧：
/// 「本轮没拉到」不等于「没有音频」。空闲判定必须看最近一次成功
/// 拉帧的年龄，否则 idle 补帧会在真帧间隙反复把显示面刷回地板
/// （2026-12-03 ACE6T 真机实报的全黑根因）。
class CaptureVizFreshness {
  CaptureVizFreshness({this.freshMs = 400});

  /// 判定新鲜的窗口：窗口内拉到过真帧即视为「有音频在流」。
  final int freshMs;

  int _lastOkMs = 0; // 0 = 本会话尚未拉到过

  void markOk(int nowMs) => _lastOkMs = nowMs;

  bool isFresh(int nowMs) => _lastOkMs != 0 && nowMs - _lastOkMs < freshMs;
}
