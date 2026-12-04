/// 系统全局效果端口（Android，2026-12-04）。
///
/// Poweramp EQ 同款路径：把系统内置 DynamicsProcessing AudioEffect 挂到
/// session 0（全局输出混音）就地处理——不捕获、不重放、无双重音频，
/// 无需 Shizuku/Root。能力限于 EQ/低音/压限/限制器近似，其余自研效果
/// 在该模式不参与（UI 必须如实标注）。
library;

class SystemFxResult {
  final bool ok;
  final String? error;
  final bool attached;

  const SystemFxResult(this.ok, {this.error, this.attached = false});

  static const SystemFxResult fail = SystemFxResult(false, error: 'unsupported');
}

abstract class SystemFxPort {
  /// 该平台是否具备该能力（Android API 28+）。
  bool get supported;

  Future<bool> available();

  /// 首次 attach（内部会创建 AudioEffect 并启用）；失败返回 error 短码。
  Future<SystemFxResult> attach(Map<String, Object?> params);

  /// 运行中更新参数（重建 DP Config）。
  Future<SystemFxResult> update(Map<String, Object?> params);

  Future<SystemFxResult> detach();

  Future<bool> attached();
}

/// 无该能力的平台（桌面/旧 Android）。
class NullSystemFxPort implements SystemFxPort {
  const NullSystemFxPort();

  @override
  bool get supported => false;

  @override
  Future<bool> available() async => false;

  @override
  Future<SystemFxResult> attach(Map<String, Object?> params) async =>
      SystemFxResult.fail;

  @override
  Future<SystemFxResult> update(Map<String, Object?> params) async =>
      SystemFxResult.fail;

  @override
  Future<SystemFxResult> detach() async => const SystemFxResult(true);

  @override
  Future<bool> attached() async => false;
}
