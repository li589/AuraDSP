// platform_profile.dart —— App 侧平台查询的**唯一**落点（M4）。
//
// 方案：docs/10-架构/跨平台基础框架与平台依赖剥离方案-2026-10-29.md §10。
// 规则（门禁 test/smoke/smoke_dart_platform_quarantine.py）：
//   `Platform.is*` 只允许出现在 lib/platform/ 内；业务文件一律经本文件查询。
//
// 本文件只读环境与编译期常量，无 IO 副作用，可安全被 UI / isolate 引用。
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Android App 内捕获的固定采样率（M-A3）。
///
/// `AudioPlaybackCapture` 的系统混音面按 48 kHz 提供数据，抓 44.1k 会被系统
/// 隐式重采样一次、抓 96k 又拿不到（AudioRecord 在捕获配置下只保证 48k）。
/// 因此 Android 上引擎也按 48 kHz 创建，抓取率 == 引擎率，链前零重采样
/// （计划书 §M-A3 第 6 条：宁可固定，也不自研重采样）。
const int kAndroidCaptureRate = 48000;

/// 捕获泵每块的帧数：256 帧 @48k ≈ 5.33 ms，兼顾延迟与调度抖动。
const int kAndroidCaptureFrames = 256;

abstract final class PlatformProfile {
  /// 归一化平台标识：windows / android / linux / macos / other。
  static String get os {
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    if (Platform.isLinux) return 'linux';
    if (Platform.isMacOS) return 'macos';
    return 'other';
  }

  /// 宿主架构标识（PLG-57）：x64 / x86 / arm64，无法判定时为空串。
  /// 取当前进程 ABI（`Abi.current()`），与 native `hostNativeHostArch()`
  /// 的编译目标架构同口径——ARM64 Windows 上模拟运行的 x64 进程仍报 x64，
  /// 这样 VST3 bundle 架构目录优先级与 native `resolvePluginBundleBinary`
  /// 一致，不会在 x64 引擎里优先挑 arm64-win。
  static String get hostArch {
    final abi = Abi.current().toString();
    if (abi.endsWith('_arm64')) return 'arm64';
    if (abi.endsWith('_x64')) return 'x64';
    if (abi.endsWith('_ia32')) return 'x86';
    return '';
  }

  /// Windows 原生组件（VAIO/ASIO 驱动、APO、桥）可用。
  /// 取代 state_audio_modes.dart 的 9 处 `Platform.isWindows` 守卫。

  /// 操作系统显示串（设置-系统引擎卡只读展示；第四十四轮
  /// S3）。Dart 的 operatingSystemVersion 在 Windows 上形如
  /// `"Windows 10 IoT …" 10.0 (Build 19044)`——产品名自带
  /// 引号，直接上屏即 user 报告的「为什么还有引号」；此处
  /// 清洗后展示。Linux 的 Dart 串为内核版本串（无引号问题），
  /// 原样清洗展示。
  static String get osDisplay => cleanOsVersion(
    Platform.operatingSystemVersion,
    isWindows: Platform.isWindows,
    isAndroid: Platform.isAndroid,
  );

  /// 纯函数（可单测）：去掉 Windows 产品名外层的引号，其余
  /// 平台仅作兜底去引号。
  ///
  /// Android（2026-12-04 user 裁定）：Dart 原串可能是
  /// `16 (BP2A...)` 或 OEM 显示串 `PLR110_16.0.10.500(CN01)`，
  /// 直接上屏会把机型/定制版本号当成系统版本。这里只提取
  /// Android 主版本，统一输出 `Android 16`。
  static String cleanOsVersion(
    String raw, {
    required bool isWindows,
    bool isAndroid = false,
  }) {
    final s = raw.trim();
    if (isAndroid) {
      final m = RegExp(r'Android\s+(\d{1,2})', caseSensitive: false)
              .firstMatch(s) ??
          RegExp(r'_(\d{1,2})(?:\.\d+)+').firstMatch(s) ??
          RegExp(r'^(\d{1,2})(?:\.|\s|$)').firstMatch(s);
      if (m != null) return 'Android ${m.group(1)}';
      return s.replaceAll('"', '');
    }
    if (isWindows) {
      final m = RegExp(r'^"([^"]+)"\s*(.*)$').firstMatch(s);
      if (m != null) {
        final rest = m.group(2)!.trim();
        return rest.isEmpty ? m.group(1)! : '${m.group(1)} $rest';
      }
    }
    return s.replaceAll('"', '');
  }

  /// 界面形态标签（左栏底部 / 关于页）：桌面形态（Windows/Linux）
  /// 统一为 Desktop；Android、macOS 按平台显示（owner 口径，
  /// macOS 显示 Macbook）。
  static String get formLabel {
    switch (os) {
      case 'android':
        return 'Android';
      case 'macos':
        return 'Macbook';
      default:
        return 'Desktop';
    }
  }

  static bool get isWindows => Platform.isWindows;
  static bool get isLinux => Platform.isLinux;
  static bool get isAndroid => Platform.isAndroid;
  static bool get isMacOS => Platform.isMacOS;
  static bool get isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static String? _overrideConfigDir;
  static String? _overrideDataDir;
  static String? _overrideBuiltinResourcesDir;

  /// 启动期注入平台私有存储根目录（如 Android MethodChannel 返回的 filesDir 派生目录）。
  static void configureStorageDirs({
    String? configDir,
    String? dataDir,
    String? builtinResourcesDir,
  }) {
    _overrideConfigDir = (configDir != null && configDir.isNotEmpty)
        ? configDir
        : null;
    _overrideDataDir = (dataDir != null && dataDir.isNotEmpty) ? dataDir : null;
    _overrideBuiltinResourcesDir =
        (builtinResourcesDir != null && builtinResourcesDir.isNotEmpty)
        ? builtinResourcesDir
        : null;
  }

  /// Android/移动端内置资产解包根目录覆盖（无 EXE 旁目录的平台使用）。
  static String? get builtinResourcesDirOverride =>
      _overrideBuiltinResourcesDir;

  /// 默认输入能力（首个指针事件到达前的首帧默认值）：触屏平台按触屏起，
  /// 其余按指针（鼠标）起。
  ///
  /// 平台判定按 M4 铁律只许落在本文件——业务层（含 `core/ui_helpers.dart`）
  /// 一律经此门面取，不得直读 `defaultTargetPlatform` / `Platform.is*`
  /// （门禁 `smoke_dart_platform_quarantine.py` 守护）。
  static bool get prefersTouchInput =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// UI 层的 Android 判定：跟 `debugDefaultTargetPlatformOverride` 走，
  /// 控件测试可改写；[isAndroid] 是 `dart:io` 的宿主事实，测试沙箱里恒为假。
  /// 两者都只许在本文件读平台 API（门禁 `smoke_dart_platform_quarantine` 守护）。
  static bool get uiIsAndroid =>
      defaultTargetPlatform == TargetPlatform.android;

  static bool get supportsBridges => Platform.isWindows;

  /// 本平台插件宿主**实际可用**的格式白名单（能力驱动，不是平台名开关）。
  ///
  /// 口径来源：`engine/plugins/driver/plugin_driver_registry.cpp` ——
  /// CLAP / VST3 恒注册，VST2 仅在 `_WIN32` / `__linux__` 注册；引擎
  /// `formats/` 目录只有 clap / vst2 / vst3，没有 LV2 / AU。token 与
  /// `PluginFormat.fromString` 的入参一致（vst3 / clap / vst2）。
  ///
  /// 返回空列表 = 本平台没有插件宿主运行时（Android / iOS / macOS 现状）：
  /// UI 侧一律据此**整页隐藏插件页**（宽屏左栏不出现该项、窄屏顶栏不出现
  /// 入口图标），不要写成"先显示再提示不支持"。
  static List<String> get supportedPluginFormats {
    final override = _pluginFormatsOverride;
    if (override != null) return override;
    if (Platform.isWindows || Platform.isLinux) {
      return const <String>['vst3', 'clap', 'vst2'];
    }
    return const <String>[];
  }

  static List<String>? _pluginFormatsOverride;

  /// 测试注入：模拟"平台无插件宿主"等分支（生产代码不得调用）。
  @visibleForTesting
  static void debugOverridePluginFormats(List<String>? formats) {
    _pluginFormatsOverride = formats;
  }

  /// 插件页可达性：唯一判据是格式白名单非空。
  /// VST3/CLAP（+VST2）插件宿主管线可用（Windows/Linux）。
  static bool get supportsPlugins => supportedPluginFormats.isNotEmpty;

  /// 本地设备泵循环（AudioOut）可用。
  /// R4（M6 审查遗留）：与实现保持一致——Windows 走 WASAPI，Linux 走
  /// PulseAudio simple API（`audio_out_linux.dart`，S3 / ADR-012 D-6 起），
  /// `createAudioOut()` 工厂按 OS 分派，两边能力位与实现一致。
  static bool get supportsLocalDevice => Platform.isWindows || Platform.isLinux;

  /// App 内**无 Root 捕获**可用（M-A3）：MediaProjection 抓其它应用的播放，
  /// 处理后经 AudioTrack 放回。Android 是唯一落点——桌面走设备泵，
  /// iOS 没有等价的播放捕获 API。
  static bool get supportsAppAudioCapture => Platform.isAndroid;

  /// 是否支持系统桌面窗口管理与真全屏切换。
  static bool get supportsWindowManagement =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Windows 便携包标记文件名（与 `auradsp_app.exe` 同目录，由打包器
  /// 写入便携 zip / dist 绿色目录；Setup 载荷剥离）。存在时配置与数据
  /// 落包内 `portable_data/`，不再与安装版共享 %APPDATA%/AuraDSP
  /// （2026-12-29 owner 第一批反馈：便携包继承安装版 System APO 配置）。
  static const String portableFlagName = 'portable.flag';
  static const String portableDataDirName = 'portable_data';

  /// 纯路径解析（可单测）：标记在位时返回 `<exeDir>/portable_data`。
  @visibleForTesting
  static String? portableStorageDir({
    required String exeDir,
    required bool flagPresent,
  }) {
    if (!flagPresent) return null;
    return '$exeDir${Platform.pathSeparator}$portableDataDirName';
  }

  static String? _windowsPortableDir() {
    final dir = executableDir;
    final flag = File(
      '$dir${Platform.pathSeparator}$portableFlagName',
    );
    return portableStorageDir(exeDir: dir, flagPresent: flag.existsSync());
  }

  /// 配置根目录（Windows: %APPDATA%/AuraDSP，便携包为 exe 同目录
  /// portable_data/；Linux: XDG，见下；其它: ~/.config/auradsp）。
  ///
  /// Linux 按 XDG Base Directory 规范（S5b）：`$XDG_CONFIG_HOME/auradsp`，
  /// 未设时 `~/.config/auradsp`。XDG 变量为相对路径时按规范忽略。
  /// `$HOME` 缺失时回退系统临时目录——旧实现回退 `'.'` 会把配置散落到
  /// 进程工作目录（方案 §S5b 登记的问题），不再复现。
  static String get configDir {
    final over = _overrideConfigDir;
    if (over != null && over.isNotEmpty) return over;
    if (Platform.isWindows) {
      final portable = _windowsPortableDir();
      if (portable != null) return portable;
      final appData = Platform.environment['APPDATA'];
      return appData != null
          ? '$appData${Platform.pathSeparator}AuraDSP'
          : 'AuraDSP';
    }
    final sep = Platform.pathSeparator;
    if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_CONFIG_HOME'];
      if (xdg != null && xdg.startsWith('/')) {
        return [xdg, 'auradsp'].join(sep);
      }
    }
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return [Directory.systemTemp.path, 'auradsp'].join(sep);
    }
    return [home, '.config', 'auradsp'].join(sep);
  }

  /// XDG 配置主目录本身（Linux: $XDG_CONFIG_HOME，未设时 ~/.config；
  /// HOME 缺失时为系统临时目录）。autostart 等需要在 auradsp 子目录
  /// 之外落点的场景用它与 [configDir] 保持同源规则；非 Linux 返回
  /// [configDir]（其它平台无此概念，调用方只在 Linux 使用）。
  static String get xdgConfigHome {
    if (!Platform.isLinux) return configDir;
    final sep = Platform.pathSeparator;
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    if (xdg != null && xdg.startsWith('/')) return xdg;
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return Directory.systemTemp.path;
    return [home, '.config'].join(sep);
  }

  /// 用户数据根目录（预设 / 会话 / 插件数据 / 脚本库等，S5b XDG 拆分）。
  ///
  /// Linux: `$XDG_DATA_HOME/auradsp`，未设时 `~/.local/share/auradsp`；
  /// 其它平台与 [configDir] 相同（Windows 历史布局不变）。拆分前 Linux
  /// 存量数据由 ConfigManager 首次访问时迁移（见 core/config.dart）。
  static String get dataDir {
    final over = _overrideDataDir;
    if (over != null && over.isNotEmpty) return over;
    if (!Platform.isLinux) return configDir;
    final sep = Platform.pathSeparator;
    final xdg = Platform.environment['XDG_DATA_HOME'];
    if (xdg != null && xdg.startsWith('/')) {
      return [xdg, 'auradsp'].join(sep);
    }
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return [Directory.systemTemp.path, 'auradsp'].join(sep);
    }
    return [home, '.local', 'share', 'auradsp'].join(sep);
  }

  /// 当前可执行文件所在目录（安装目录；资源探测的基线）。
  static String get executableDir =>
      File(Platform.resolvedExecutable).parent.path;

  /// 是否运行在 `flutter test` 沙箱（测试进程自带 FLUTTER_TEST=true）。
  static bool get isTestRun => Platform.environment['FLUTTER_TEST'] == 'true';

  /// 比较用路径键：Windows 大小写不敏感，其余平台保留原样。
  static String pathKey(String path) =>
      Platform.isWindows ? path.toLowerCase() : path;

  /// 路径输入框占位示例。
  static String pathPlaceholder({required bool directory, String? extension}) {
    if (Platform.isWindows) {
      return directory
          ? r'C:\Path\To\Folder'
          : 'C:\\Path\\To\\file.${extension ?? 'ext'}';
    }
    return directory
        ? '/path/to/folder'
        : '/path/to/file.${extension ?? 'ext'}';
  }

  /// 开发期 CWD 相对候选是否启用（APP3-01 库候选、APP1-120 资源候选
  /// 共用）：正式包恒关——候选一律锚定可执行文件目录，裸名/CWD 相对
  /// 路径不再交给系统加载器（CWD 种植同名库即可劫持）；资源候选同理，
  /// 伪造的 assets/ 目录不能引导初始资源目录。flutter test 与显式
  /// 环境变量 AURADSP_DEV_LIBRARY_CANDIDATES=1 时才追加开发候选
  /// （库候选仍以绝对路径形式给出）。环境变量沿用库候选的历史命名，
  /// 资源候选不另设开关——两者表达的是同一件事：「我在仓库里跑」。
  static bool get devCandidatesEnabled =>
      isTestRun ||
      Platform.environment['AURADSP_DEV_LIBRARY_CANDIDATES'] == '1';

  /// 把相对候选锚定到 [executableDir]（纯函数，可单测）。
  /// [installedRelative] 恒启用；[devRelative] 仅
  /// [includeDevCandidates] 时以 [devBaseDir]（默认 CWD）为锚追加。
  @visibleForTesting
  static List<String> anchoredLibraryCandidates({
    required String executableDir,
    required List<String> installedRelative,
    List<String> devRelative = const [],
    bool includeDevCandidates = false,
    String? devBaseDir,
  }) {
    final sep = Platform.pathSeparator;
    String join(String base, String rel) =>
        '$base$sep${rel.replaceAll('/', sep).replaceAll(r'\', sep)}';
    return [
      for (final rel in installedRelative) join(executableDir, rel),
      if (includeDevCandidates)
        for (final rel in devRelative)
          join(devBaseDir ?? Directory.current.path, rel),
    ];
  }

  static List<String> _anchored(
    List<String> installedRelative, {
    List<String> devRelative = const [],
  }) =>
      anchoredLibraryCandidates(
        executableDir: executableDir,
        installedRelative: installedRelative,
        devRelative: devRelative,
        includeDevCandidates: devCandidatesEnabled,
      );

  /// 引擎库候选（按加载顺序，APP3-01 后恒为绝对路径；
  /// Android 例外：APK nativeLibraryDir 在链接器默认搜索路径上）。
  static List<String> get engineLibraryCandidates {
    if (Platform.isWindows) {
      return _anchored(
        const ['auradsp_engine.dll', r'engine\auradsp_engine.dll'],
        devRelative: const [
          r'build\windows\x64\runner\Release\auradsp_engine.dll',
          r'build\windows\x64\runner\Debug\auradsp_engine.dll',
          r'..\..\core\desktop\windows\out\Release\auradsp_engine.dll',
          r'core\desktop\windows\out\Release\auradsp_engine.dll',
        ],
      );
    }
    if (Platform.isLinux) {
      return _anchored(
        const [
          'lib/libauradsp_engine.so', // bundle 布局：exe 旁 lib/
          'libauradsp_engine.so',
          'engine/libauradsp_engine.so',
        ],
        devRelative: const [
          'build/linux/x64/release/bundle/lib/libauradsp_engine.so',
          '../../core/desktop/linux/out/Release/libauradsp_engine.so',
          'core/desktop/linux/out/Release/libauradsp_engine.so',
        ],
      );
    }
    if (Platform.isAndroid) {
      return const ['libauradsp_engine.so'];
    }
    if (Platform.isMacOS) {
      return _anchored(
          const ['auradsp_engine.dylib', 'engine/auradsp_engine.dylib']);
    }
    return const [];
  }

  /// 桥产品名（不含扩展名）。
  static const Map<String, String> _bridgeBaseNames = {
    'vm': 'auravm_bridge',
    'asio': 'auraasio_bridge',
    'vaio': 'auravaio_bridge',
  };

  /// 桥 DLL 覆盖环境变量（Windows 现状；跨平台沿用同名变量）。
  static const Map<String, String> _bridgeEnvVars = {
    'vm': 'AURADSP_VB_BRIDGE_DLL',
    'asio': 'AURADSP_ASIO_BRIDGE_DLL',
    'vaio': 'AURADSP_VAIO_BRIDGE_DLL',
  };

  /// 桥库文件名（按平台扩展名）。未知 id 返回空串。
  static String bridgeLibraryName(String id) {
    final base = _bridgeBaseNames[id];
    if (base == null) return '';
    if (Platform.isWindows) return '$base.dll';
    if (Platform.isMacOS) return 'lib$base.dylib';
    return 'lib$base.so';
  }

  /// 桥库覆盖环境变量名。未知 id 返回空串。
  static String bridgeEnvVar(String id) => _bridgeEnvVars[id] ?? '';

  /// 桥库候选路径（按加载顺序，锚定 exe 目录，APP3-01）。
  static List<String> bridgeLibraryCandidates(String id) {
    final name = bridgeLibraryName(id);
    if (name.isEmpty) return const [];
    return _anchored([name, 'lib/$name', 'engine/$name']);
  }

  /// Linux bundle 内 projectM 桥的实际文件名：CMake 以
  /// OUTPUT_NAME auradsp_projectm_bridge + PREFIX "" 安装到 lib/，
  /// 落盘为 lib/auradsp_projectm_bridge.so（无 lib 前缀）。旧候选表
  /// 只列了 lib/libauradsp_projectm_bridge.so，导致 AppImage/包内
  /// 桥永远加载失败、全部 MilkDrop 预设回退原生样式。
  static const List<String> linuxProjectMBridgeInstalledCandidates = [
    'lib/auradsp_projectm_bridge.so',
    'lib/libauradsp_projectm_bridge.so',
    'auradsp_projectm_bridge.so',
    'libauradsp_projectm_bridge.so',
    'engine/libauradsp_projectm_bridge.so',
    'engine/auradsp_projectm_bridge.so',
  ];

  /// Optional libprojectM bridge library candidates. The bridge is only
  /// enabled when the native build explicitly links an external projectM SDK.
  /// Desktop candidates are anchored to the executable dir (APP3-01);
  /// Android relies on the APK nativeLibraryDir search path.
  static List<String> get projectMBridgeLibraryCandidates {
    if (Platform.isAndroid) {
      return const [
        'libauradsp_projectm_bridge.so',
        'auradsp_projectm_bridge.so',
      ];
    }
    if (Platform.isWindows) {
      return _anchored(const [
        'auradsp_projectm_bridge.dll',
        r'engine\auradsp_projectm_bridge.dll',
      ]);
    }
    if (Platform.isLinux) {
      return _anchored(linuxProjectMBridgeInstalledCandidates);
    }
    if (Platform.isMacOS) {
      return _anchored(const [
        'libauradsp_projectm_bridge.dylib',
        'auradsp_projectm_bridge.dylib',
        'engine/auradsp_projectm_bridge.dylib',
      ]);
    }
    return const [];
  }
}
