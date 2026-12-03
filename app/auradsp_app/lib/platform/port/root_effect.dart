/// Root 经典模式的效果 attach 端口（B5c）。
///
/// 语义：App 进程创建 `AudioEffect(type, impl, priority, session)` 句柄，
/// AudioFlinger 把 libauradsp_effect.so 的效果实例挂到目标会话（session 0
/// = 全局后混音）。DSP 在 audioserver/效果 HAL 进程运行；App 进程死亡
/// 即自动释放、恢复原声。桌面没有这条通道，走 [NullRootEffectPort]。
///
/// 错误一律短码（no_module / denied / unsupported / create_failed），
/// 由调用方翻译成用户文案——与 AudioCapturePort 同一约定。
library;

/// attach 结果。[attached] 为 false 时 [error] 是原生短码。
class RootEffectAttachResult {
  final bool attached;
  final String? error;

  const RootEffectAttachResult(this.attached, this.error);

  const RootEffectAttachResult.ok() : this(true, null);
}

/// 当前 attach 态（原生真值的镜像）。
class RootEffectStatus {
  final bool attached;
  final bool enabled;
  final int session;

  const RootEffectStatus(
      {this.attached = false, this.enabled = false, this.session = -1});

  static const idle = RootEffectStatus();
}

abstract class RootEffectPort {
  /// 该平台是否有此通道（仅 Android 且模块在位）。
  bool get supported;

  /// 挂载并启用。session 0 = 全局（经典模式）。
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0});

  Future<void> detach();

  Future<bool> setEnabled(bool enabled);

  /// 拉一次 attach 真值（App 重启后与原生对齐用）。
  Future<RootEffectStatus> status();
}

/// 无该通道平台的空实现。
class NullRootEffectPort implements RootEffectPort {
  const NullRootEffectPort();

  @override
  bool get supported => false;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) async =>
      const RootEffectAttachResult(false, 'unsupported');

  @override
  Future<void> detach() async {}

  @override
  Future<bool> setEnabled(bool enabled) async => false;

  @override
  Future<RootEffectStatus> status() async => RootEffectStatus.idle;
}
