/// 引擎会话端口（B3，2026-12-03）。
///
/// 语义：一次「处理会话」的生命周期。start = 让引擎开始被驱动
/// （Rootless 两模式 = 捕获泵起跑；Root 两模式 = 效果 attach 生效），
/// stop = 结束会话。参数面不在本端口——各模式沿用既有参数通道
/// （Dart→isolate 消息 / AudioEffect.setParameter），避免第二套参数真相源。
///
/// 实现归属：B5a/B5b（本地泵会话）、B5c/B5d（远程效果会话）。本契约
/// 与 [NullEngineSession] 先行，让模式状态机与 UI 可按端口测试。
library;

/// 启动结果。[error] 为原生短码（denied / no_engine / attach_failed …），
/// 文案由调用方翻译。
class EngineSessionStartResult {
  final bool started;
  final String? error;

  const EngineSessionStartResult(this.started, this.error);

  const EngineSessionStartResult.ok() : this(true, null);
}

/// 会话当前态；错误只在有错时给。
class EngineSessionStatus {
  final bool active;
  final String? error;

  const EngineSessionStatus(this.active, this.error);

  static const idle = EngineSessionStatus(false, null);
}

abstract interface class EngineSessionPort {
  /// 该模式在当前设备上是否有真实实现（决定 UI 是否可选中）。
  bool get supported;

  /// 当前会话是否在跑（powerOn 的真值来源）。
  bool get active;

  Future<EngineSessionStartResult> start();

  Future<void> stop();

  /// 拉一次当前态（App 重启后与原生侧对齐用）。
  Future<EngineSessionStatus> status();

  /// 会话态变化流（广播）。
  Stream<EngineSessionStatus> get changes;
}

/// 无会话实现（未接线的模式 / 测试）。
class NullEngineSession implements EngineSessionPort {
  const NullEngineSession();

  @override
  bool get supported => false;

  @override
  bool get active => false;

  @override
  Future<EngineSessionStartResult> start() async =>
      const EngineSessionStartResult(false, 'unsupported');

  @override
  Future<void> stop() async {}

  @override
  Future<EngineSessionStatus> status() async => EngineSessionStatus.idle;

  @override
  Stream<EngineSessionStatus> get changes => const Stream.empty();
}
