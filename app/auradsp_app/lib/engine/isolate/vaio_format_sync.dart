/// VAIO 捕获格式同步的纯决策与节流状态。
///
/// `vaio_sync_formats` 原生只接受 2/8 两档：任何大于 2 的引擎工作宽度
/// 都归到 8，与 channels.mode=0/1 无关。采样率必须是当前真实输出/桥环
/// 的已知值；未知时返回 null，调用方不得用配置值或旧引擎率猜测。
library;

const int kVaioSyncRetryInitialMs = 2000;
const int kVaioSyncRetryMaxMs = 30000;

/// 与 VaioFormatSync.cpp 的捕获表白名单保持一致；其他率由原生回退 48k。
int vaioCaptureRate(int actualRate) {
  if (actualRate == 44100 || actualRate == 48000 || actualRate == 96000) {
    return actualRate;
  }
  return 48000;
}

int? vaioCaptureChannels(int? effectiveEngineChannels) {
  if (effectiveEngineChannels == null || effectiveEngineChannels <= 0) {
    return null;
  }
  return effectiveEngineChannels > 2 ? 8 : 2;
}

/// 选择格式同步的真实速率来源。
///
/// 本地 WASAPI/ALSA/Pulse 输出实际启动时，其协商率优先；VAIO 桥接管后
/// 本地输出已 stop，此时使用桥 status 的 `sr`（原生引擎创建率：物理
/// WASAPI mix rate，或无物理输出时的环率），缺失时退回 `ringSr`。
/// 两者都未知时返回 null，绝不用创建本地引擎时的旧 engineRateHz 冒充。
int? vaioSyncRate({
  required bool localOutputActive,
  required int localOutputRate,
  required int bridgeRingRate,
  required int bridgeOutputRate,
}) {
  final rate = localOutputActive
      ? localOutputRate
      : (bridgeOutputRate > 0 ? bridgeOutputRate : bridgeRingRate);
  return rate > 0 ? rate : null;
}

class VaioFormatSyncState {
  int _committedRate = 0;
  int _committedChannels = 0;
  int _failures = 0;
  int _nextAttemptAtMs = 0;
  int _failedRate = 0;
  int _failedChannels = 0;
  int _lastAttemptAtMs = 0;

  int get committedRate => _committedRate;
  int get committedChannels => _committedChannels;
  int get nextAttemptAtMs => _nextAttemptAtMs;
  int get failureCount => _failures;

  bool shouldAttempt({
    required int nowMs,
    required int rate,
    required int channels,
  }) {
    if (rate <= 0 || (channels != 2 && channels != 8)) return false;
    final changed = rate != _committedRate || channels != _committedChannels;
    if (!changed) return false;
    final targetChanged = rate != _failedRate || channels != _failedChannels;
    // 目标变化也至少遵守初始重试间隔，避免自动档位抖动时每 500ms
    // 都打一次 COM；同目标连续失败按指数退避到 30s。
    final earliest = targetChanged && _failures > 0
        ? _lastAttemptAtMs + kVaioSyncRetryInitialMs
        : _nextAttemptAtMs;
    return _failures == 0 || nowMs >= earliest;
  }

  void onSuccess({required int rate, required int channels}) {
    _committedRate = rate;
    _committedChannels = channels;
    _failures = 0;
    _lastAttemptAtMs = 0;
    _nextAttemptAtMs = 0;
    _failedRate = 0;
    _failedChannels = 0;
  }

  void onFailure({
    required int nowMs,
    required int rate,
    required int channels,
  }) {
    if (rate == _failedRate && channels == _failedChannels) {
      _failures++;
    } else {
      _failures = 1;
    }
    _failedRate = rate;
    _failedChannels = channels;
    _lastAttemptAtMs = nowMs;
    // 失败的 SetDeviceFormat 也可能已产生部分效果，旧目标的成功快照
    // 不能继续证明端点仍是旧格式；清空后任何目标都需重新确认成功。
    _committedRate = 0;
    _committedChannels = 0;
    final exponent = _failures < 5 ? _failures - 1 : 4;
    var delay = kVaioSyncRetryInitialMs << exponent;
    if (delay > kVaioSyncRetryMaxMs) delay = kVaioSyncRetryMaxMs;
    _nextAttemptAtMs = nowMs + delay;
  }

  void reset() {
    _committedRate = 0;
    _committedChannels = 0;
    _failures = 0;
    _lastAttemptAtMs = 0;
    _nextAttemptAtMs = 0;
    _failedRate = 0;
    _failedChannels = 0;
  }
}
