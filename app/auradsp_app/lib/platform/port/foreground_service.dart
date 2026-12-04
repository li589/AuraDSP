// foreground_service.dart — 前台服务端口（离开前台后保活音频处理）。
//
// 方案：docs/20-执行/Android-Next实施方案-2026-12-03.md M-A2 第 4 项。
// 只有 Android 有这个概念（`foregroundServiceType="mediaPlayback"`）：
// 没有前台服务时，进程在后台会被系统按内存压力或电池优化直接清掉，
// 音频线（M-A3 的 MediaProjection 捕获）必然断流。
//
// 本阶段是**骨架**：服务只挂常驻通知、不接音频。M-A3 接入捕获后，
// 触发时机从「App 离开前台」改为「确实在处理音频」，端口契约不变。
abstract interface class ForegroundServicePort {
  /// 本平台是否有前台服务能力（决定调用方要不要白调）。
  bool get supported;

  /// 起服务（幂等）。返回 false 表示系统拒绝（Android 12+ 有后台启动限制）。
  Future<bool> start();

  /// 停服务（幂等）。
  Future<void> stop();

  /// 当前是否在跑（真机排查用；无能力的平台恒 false）。
  Future<bool> get running;
}

/// 无前台服务能力的平台（Windows / Linux / macOS / 测试）。
final class NullForegroundService implements ForegroundServicePort {
  const NullForegroundService();

  @override
  bool get supported => false;

  @override
  Future<bool> start() async => false;

  @override
  Future<void> stop() async {}

  @override
  Future<bool> get running async => false;
}
