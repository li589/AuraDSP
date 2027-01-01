/// Shizuku 端口（B5b）：Rootless Shizuku 模式的能力边界。
///
/// 语义：「借 shell 身份的 Shizuku 服务」做三件事——探测可用性、请求授权
/// （含 DUMP/RECORD_AUDIO 自动授权）、列出当前出声应用（会话表）。
/// 桌面/无 Shizuku 平台落 [NullShizukuPort]，一切返回"不可用"，不假装。
///
/// 注意：shell 身份没有 per-app 音量/静音能力，本端口不提供、也不承诺
/// 「静音原声」——per-app 无重叠是 Root 增强模式的职责。
library;

/// 探测快照。[rootAvailable]/[moduleInstalled] 与 Shizuku 三态并列取回，
/// 四模式卡片一次渲染。
class ShizukuProbe {
  final bool installed;
  final bool running;
  final bool granted;
  final bool rootAvailable;
  final bool moduleInstalled;

  /// 是否已持有 DUMP 权限（直读会话表；附加模式可一键借 Shizuku 授予）。
  final bool dumpGranted;

  const ShizukuProbe({
    required this.installed,
    required this.running,
    required this.granted,
    required this.rootAvailable,
    required this.moduleInstalled,
    this.dumpGranted = false,
  });

  @override
  String toString() =>
      'ShizukuProbe(installed: $installed, running: $running, granted: $granted, '
      'root: $rootAvailable, module: $moduleInstalled, dump: $dumpGranted)';
}

/// 会话表一行（当前出声应用的一条播放会话）。
class ShizukuSession {
  final int sessionId;
  final int uid;
  final String packageName;
  final String usage;
  final bool captureAllowed;

  const ShizukuSession({
    required this.sessionId,
    required this.uid,
    required this.packageName,
    required this.usage,
    required this.captureAllowed,
  });
}

abstract class ShizukuPort {
  /// 四模式探测；宿主平台不支持时返回 null（UI 保持"未知"而非谎报不可用）。
  Future<ShizukuProbe?> probe();

  /// 弹 Shizuku 授权框并等结果；已授权直接 true。返回后调用方应重新 [probe]。
  Future<bool> requestPermission();

  /// 自动授权 DUMP + RECORD_AUDIO（借 shell 身份 pm grant）。
  Future<bool> grantSelf();

  /// 跳到 Shizuku App 前端（未运行时引导用户去启动它）。
  Future<bool> openShizuku();

  /// 当前出声应用快照；不可用时空列表。
  Future<List<ShizukuSession>> sessions();
}

/// 无 Shizuku 能力的平台（桌面 / iOS 等）。
class NullShizukuPort implements ShizukuPort {
  const NullShizukuPort();

  @override
  Future<ShizukuProbe?> probe() async => null;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<bool> grantSelf() async => false;

  @override
  Future<bool> openShizuku() async => false;

  @override
  Future<List<ShizukuSession>> sessions() async => const [];
}
