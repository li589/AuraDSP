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

/// RV22-APP-03：文件解码期 transport 意图。
///
/// 解码移出音频 isolate 后命令不再全序：解码 await 期间到达的
/// sourcepause/sourceseek 此前被吞（桥数据未提交、本地 FileSource
/// 未建立），解码完成无条件从头播放。意图按 source 请求 id 记录，
/// start 提交后由调用方取走应用；新源命令 [begin] 覆盖旧意图。
class PendingSourceTransport {
  int? _reqId;
  bool? _paused;
  double? _seekRatio;

  /// 新文件源命令开始解码：认领请求并清空旧意图（新源自未暂停、
  /// 位置 0 起，暂停/定位只认本请求解码期内到达的命令）。
  void begin(int reqId) {
    _reqId = reqId;
    _paused = null;
    _seekRatio = null;
  }

  bool get isPending => _reqId != null;

  void recordPause(bool paused) {
    if (_reqId == null) return;
    _paused = paused;
  }

  void recordSeek(double ratio) {
    if (_reqId == null) return;
    _seekRatio = ratio.clamp(0.0, 1.0).toDouble();
  }

  /// start 提交后取走本请求的意图；请求不匹配（已被新源取代）
  /// 返回 null 且不清空新请求的意图。
  ({bool? paused, double? seekRatio})? take(int reqId) {
    if (_reqId != reqId) return null;
    final intent = (paused: _paused, seekRatio: _seekRatio);
    _reqId = null;
    _paused = null;
    _seekRatio = null;
    return intent;
  }

  /// 新源命令（任意 kind）到达：旧解码意图整体作废。
  void reset() {
    _reqId = null;
    _paused = null;
    _seekRatio = null;
  }

  /// 解码失败/停源：丢弃意图（请求匹配时）。
  void clear(int reqId) {
    if (_reqId == reqId) {
      _reqId = null;
      _paused = null;
      _seekRatio = null;
    }
  }
}
