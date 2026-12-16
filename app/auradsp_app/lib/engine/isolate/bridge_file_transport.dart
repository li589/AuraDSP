/// 桥文件测试源的传输提交状态。
///
/// 桥没有测试游标回读，位置只能继续使用「已提交基点 + 墙钟」估算。
/// 关键点是：暂停/恢复/定位的目标值不得在原生调用成功前提交；失败时
/// 保留调用前的 paused/baseFrame/startedAt，供调用方立即回发真实状态。
library;

class BridgeFileTransportState {
  int baseFrame = 0;
  int startedAtMs = 0;
  bool paused = false;

  void reset() {
    baseFrame = 0;
    startedAtMs = 0;
    paused = false;
  }

  /// 新文件或重新注入成功：从 [frame] 开始播放。
  void commitStart(int frame, int nowMs) {
    baseFrame = frame;
    startedAtMs = nowMs;
    paused = false;
  }

  /// 仅 testStart rc==0 时提交；失败保留调用前的完整传输快照。
  bool completeStart(int? rc, int frame, int nowMs) {
    if (rc != 0) return false;
    commitStart(frame, nowMs);
    return true;
  }

  /// testStop 成功后才冻结到 [frame]；失败时保持原播放时钟。
  bool completePause(int? rc, int frame) {
    if (rc != 0) return false;
    baseFrame = frame;
    paused = true;
    return true;
  }

  /// 暂停状态下定位不调用原生注入，只提交下一次恢复的起点。
  void commitPausedSeek(int frame) {
    baseFrame = frame;
    paused = true;
  }

  int positionFrames({
    required int totalFrames,
    required int sampleRate,
    required int nowMs,
  }) {
    if (totalFrames <= 0 || sampleRate <= 0) return 0;
    if (paused) return baseFrame % totalFrames;
    final elapsedMs = nowMs - startedAtMs;
    final advance = elapsedMs > 0 ? elapsedMs * sampleRate ~/ 1000 : 0;
    return (baseFrame + advance) % totalFrames;
  }
}
