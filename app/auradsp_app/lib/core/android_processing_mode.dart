/// Android 四模式语义（B3，2026-12-03）。
///
/// 纯 Dart：模式 id ↔ 能力依赖 ↔ 可用性判定 ↔ 存量值解析。
/// 探测结果（root/模块/Shizuku）由原生侧（B5）喂入，本层不做 IO。
library;

/// 四模式（id 与 `AudioModes.android` 一一对应）。
enum AndroidProcessingMode {
  /// Rootless 独占：全局捕获 + 原声静音 + 换流输出。
  rootlessExclusive('rootless'),

  /// Rootless 附加：全局捕获 + 逐会话静音原声（系统内置 AudioEffect），
  /// 处理声走普通媒体流；不依赖 Shizuku，兼容 RootlessJamesDSP 的 rootless 思路。
  rootlessAttach('rootless_attach'),

  /// Rootless + Shizuku：会话感知、per-app 捕获白名单 + 逐会话静音原声、授权自动化。
  rootlessShizuku('rootless_shizuku'),

  /// Root 经典：session 0 全局效果（模块 + su attach）。
  rootClassic('root'),

  /// Root 增强：per-session attach，按名单直通/处理。
  rootEnhanced('root_enhanced'),

  /// 系统全局效果（2026-12-04）：session 0 的内置 DynamicsProcessing 就地处理。
  /// 免捕获、免 Root/Shizuku、无双重音频；能力限于 EQ/低音/压限/限制器近似。
  systemFx('system_fx');

  const AndroidProcessingMode(this.id);

  final String id;

  static AndroidProcessingMode? fromId(String? id) {
    for (final m in values) {
      if (m.id == id) return m;
    }
    return null;
  }

  bool get requiresRoot => this == rootClassic || this == rootEnhanced;

  bool get requiresShizuku => this == rootlessShizuku;

  /// 捕获后是否逐会话静音原声（附加 / Shizuku）；独占走流音量压零，不走这里。
  bool get mutesSessions =>
      this == rootlessAttach || this == rootlessShizuku;

  /// 一级分组 id（设置页两层选择：Rootless / Root）。
  static const familyRootless = 'rootless';
  static const familyRoot = 'root';

  /// 模式所属一级分组。
  String get family => requiresRoot ? familyRoot : familyRootless;

  /// 分组下的模式（顺序即 UI 顺序；第 9 轮 owner 裁定：附加第一、
  /// 普通独占第二）。
  static List<AndroidProcessingMode> modesOf(String family) =>
      family == familyRoot
          ? const [rootClassic, rootEnhanced]
          : const [
              rootlessAttach,
              rootlessExclusive,
              rootlessShizuku,
              systemFx,
            ];

  /// 处理是否在跑的判据（powerOn 语义分流）：
  /// Rootless 捕获两模式看捕获泵；系统全局看 DP attach；Root 两模式看效果 attach。
  bool processingActive({
    required bool captureOn,
    required bool effectAttached,
    bool systemFxAttached = false,
  }) =>
      this == systemFx
          ? systemFxAttached
          : (requiresRoot ? effectAttached : captureOn);
}

/// 能力探测结果（B5 原生侧填充；测试可自由构造）。
class ModeProbeResult {
  const ModeProbeResult({
    this.rootAvailable = false,
    this.moduleInstalled = false,
    this.shizukuInstalled = false,
    this.shizukuRunning = false,
    this.shizukuGranted = false,
    this.dumpGranted = false,
  });

  final bool rootAvailable;
  final bool moduleInstalled;
  final bool shizukuInstalled;
  final bool shizukuRunning;
  final bool shizukuGranted;

  /// 是否已持有 DUMP 权限（直读 audio_policy 会话表，用于逐会话静音原声）。
  final bool dumpGranted;

  /// 运行前真实就绪条件（捕获启动前检查）；与「是否允许进入该模式」区分：
  /// 已安装即可进入设置页的 Shizuku 引导块，由用户启动/授权后再真正就绪。
  bool get shizukuReady => shizukuRunning && shizukuGranted;
}

/// 不可用原因（UI 侧翻译成引导文案）。
enum ModeUnavailableReason { none, rootMissing, moduleMissing, shizukuMissing }

class ModeAvailability {
  const ModeAvailability(this.mode, this.reason);

  final AndroidProcessingMode mode;
  final ModeUnavailableReason reason;

  bool get available => reason == ModeUnavailableReason.none;
}

/// 有效模式解析结果。[fallbackFrom] 非空 = 存量值不可用被回退，UI 应提示。
class ResolvedAndroidMode {
  const ResolvedAndroidMode(this.mode, [this.fallbackFrom]);

  final AndroidProcessingMode mode;
  final AndroidProcessingMode? fallbackFrom;
}

/// 可用性判定 + 存量值解析（纯函数组合，无状态）。
class AndroidModeResolver {
  const AndroidModeResolver({required this.probe});

  final ModeProbeResult probe;

  ModeAvailability availability(AndroidProcessingMode mode) {
    switch (mode) {
      case AndroidProcessingMode.rootlessExclusive:
      case AndroidProcessingMode.rootlessAttach:
        // 附加模式不强制依赖 Shizuku/DUMP：有 DUMP 或控制会话广播即可
        // 静音原声，缺权限时由设置页提示并允许一键 Shizuku 授权/ADB 指引。
        return ModeAvailability(mode, ModeUnavailableReason.none);
      case AndroidProcessingMode.rootlessShizuku:
        // 可选条件只看是否已安装：未运行/未授权由模式页的引导块
        // （打开 Shizuku / 请求授权）处理，否则磁贴禁用会形成死循环。
        // 捕获启动前的 shizukuReady 检查仍在 state_audio_android 保留。
        return ModeAvailability(
            mode,
            probe.shizukuInstalled
                ? ModeUnavailableReason.none
                : ModeUnavailableReason.shizukuMissing);
      case AndroidProcessingMode.rootClassic:
      case AndroidProcessingMode.rootEnhanced:
        if (!probe.rootAvailable) {
          return ModeAvailability(mode, ModeUnavailableReason.rootMissing);
        }
        if (!probe.moduleInstalled) {
          return ModeAvailability(mode, ModeUnavailableReason.moduleMissing);
        }
        return ModeAvailability(mode, ModeUnavailableReason.none);
      case AndroidProcessingMode.systemFx:
        // 无前置依赖；个别机型 session 0 attach 会被系统拒绝，
        // 由运行时 attach 结果如实上报。
        return ModeAvailability(mode, ModeUnavailableReason.none);
    }
  }

  /// 存量值可用则沿用；不可用/未知 → 回退独占（唯一无依赖模式）。
  ResolvedAndroidMode resolve(String? storedId) {
    final stored = AndroidProcessingMode.fromId(storedId);
    if (stored == null) {
      return const ResolvedAndroidMode(
          AndroidProcessingMode.rootlessExclusive);
    }
    if (availability(stored).available) return ResolvedAndroidMode(stored);
    return ResolvedAndroidMode(
        AndroidProcessingMode.rootlessExclusive, stored);
  }
}
