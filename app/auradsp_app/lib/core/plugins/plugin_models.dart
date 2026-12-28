// plugin_models.dart — 插件领域模型（2026-10-28 从 plugin_manager.dart 拆出）。
//
// 纯数据：无 IO、无状态、无 Flutter 依赖，任何层（UI/测试/工具）都可直接引用。
// 由 plugin_manager.dart re-export，调用方仍可从插件管理器入口取到这些类型。

import '../../l10n/gen/app_localizations.dart';
import '../../platform/platform_profile.dart';

enum PluginFormat {
  vst3,
  clap,

  /// 以下三种为 2026-10-28 预留（扫描/挂载驱动尚未实现，UI 分类按钮先占位）：
  /// VST2（Windows dll / macOS vst / Linux so）、AU（macOS 独占）、
  /// LV2（Linux 开源标准）。引擎产出这些格式时列表角标/筛选即刻可用。
  vst2,
  au,
  lv2,
  unknown;

  static PluginFormat fromString(String val) {
    final s = val.toLowerCase().trim();
    if (s.contains('vst3')) return PluginFormat.vst3;
    if (s.contains('clap')) return PluginFormat.clap;
    if (s.contains('vst2') || s == 'vst') return PluginFormat.vst2;
    if (s == 'au' || s.contains('audiounit')) return PluginFormat.au;
    if (s.contains('lv2')) return PluginFormat.lv2;
    return PluginFormat.unknown;
  }

  String get label {
    switch (this) {
      case PluginFormat.vst3:
        return 'VST3';
      case PluginFormat.clap:
        return 'CLAP';
      case PluginFormat.vst2:
        return 'VST2';
      case PluginFormat.au:
        return 'AU';
      case PluginFormat.lv2:
        return 'LV2';
      case PluginFormat.unknown:
        return 'OTHER';
    }
  }
}

/// 插件元数据模型
class PluginMetadata {
  final String id;
  final String name;

  /// 插件自报名（CLAP descriptor / VST3 factory）。
  final String vendor;
  final String version;

  /// 真实分类：CLAP features 级联 / VST3 subCategories。
  /// 注意历史上曾被误填为 descriptor 的 description 自由文本（B1 已修）。
  final String category;

  /// Bundle/文件名 stem —— 用户在列表里实际选中的那一个。
  /// CLAP 的自报名与文件名可能不同（如自报名 "Element FX"、文件 KV-Element-FX）。
  final String bundleName;

  /// 自由文本描述，仅展示用，不参与分类判断。
  final String description;
  final PluginFormat format;
  final String path;
  final bool isCompatible;
  final bool is64Bit;
  final String errorMessage;

  /// 二进制目标平台（2026-12-07）：`windows` / `linux` / `macos`；
  /// 空串 = 未探测（例如经 IPC 深扫返回的条目——能加载的必然同平台）。
  /// 与 [is64Bit] 正交：别的平台的 64 位插件一样不可加载。
  final String binaryPlatform;

  /// 二进制架构（PLG-57，2026-12-28）：`x86` / `x64` / `arm64`；空串 = 未探测。
  /// 与 [is64Bit] 正交：ARM64 与 x64 同为 64 位，但宿主路由与兼容提示不同。
  final String binaryArch;

  /// 该条目是否来自快扫（纯文件头启发式，未加载模块）。
  ///
  /// 保留为数据事实：加载路据此跳过「快扫种子压过描述符真值」。
  /// **不再用于 UI 角标**——2026-12-07 业主实测：VST2 的深扫也统一走
  /// 文件头快扫（VST2 只能在宿主里 LoadLibrary，引擎进程内不碰），
  /// 于是「快扫 + id 为空」对所有 VST2 都成立，角标在列表里泛滥成灾。
  /// 一包多插件到底有几个，扫描期本就不可知，不该在扫描期给结论。
  final bool fromQuickScan;

  final bool hasEditor;

  const PluginMetadata({
    required this.id,
    required this.name,
    this.vendor = '',
    this.version = '',
    this.category = '',
    this.bundleName = '',
    this.description = '',
    required this.format,
    required this.path,
    this.isCompatible = true,
    this.is64Bit = true,
    this.errorMessage = '',
    this.binaryPlatform = '',
    this.binaryArch = '',
    this.fromQuickScan = false,
    this.hasEditor = true,
  });

  factory PluginMetadata.fromJson(Map<String, dynamic> json) {
    return PluginMetadata(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Unknown Plugin',
      vendor: json['vendor'] as String? ?? '',
      version: json['version'] as String? ?? '',
      category: json['category'] as String? ?? '',
      bundleName: json['bundleName'] as String? ?? '',
      description: json['description'] as String? ?? '',
      format: PluginFormat.fromString(json['format'] as String? ?? ''),
      path: json['path'] as String? ?? '',
      isCompatible: json['isCompatible'] as bool? ?? true,
      is64Bit:
          json['is64Bit'] as bool? ??
          (json['errorMessage']?.toString().contains('32') == true
              ? false
              : true),
      errorMessage: json['errorMessage'] as String? ?? '',
      binaryPlatform: json['binaryPlatform'] as String? ?? '',
      binaryArch: json['binaryArch'] as String? ?? '',
      fromQuickScan: json['fromQuickScan'] as bool? ?? false,
      hasEditor: json['hasEditor'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'vendor': vendor,
    'version': version,
    'category': category,
    'bundleName': bundleName,
    'description': description,
    'format': format.label,
    'path': path,
    'isCompatible': isCompatible,
    'is64Bit': is64Bit,
    'errorMessage': errorMessage,
    'binaryPlatform': binaryPlatform,
    'binaryArch': binaryArch,
    'fromQuickScan': fromQuickScan,
    'hasEditor': hasEditor,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PluginMetadata &&
          runtimeType == other.runtimeType &&
          path == other.path &&
          id == other.id;

  @override
  int get hashCode => path.hashCode ^ id.hashCode;

  /// 该条目是否为「其它平台的二进制」（2026-12-07）。
  ///
  /// 扫描期会探测文件头目标平台；在 Windows 上扫到 Linux/macOS 插件时
  /// `is64Bit` 仍是 true（位数本身没错），不可加载的唯一原因是平台不同。
  /// Android 按 `linux` 口径比较：Android 插件同样是 ELF。
  bool get isForeignPlatform {
    if (binaryPlatform.isEmpty) return false;
    final host = PlatformProfile.os == 'android' ? 'linux' : PlatformProfile.os;
    if (host == 'other') return false;
    return binaryPlatform != host;
  }

  /// 不可加载的具体原因（UI 据此显示不同角标与提示）。
  PluginCompatIssue get compatIssue {
    if (isSupported) return PluginCompatIssue.none;
    if (isForeignPlatform) return PluginCompatIssue.foreignPlatform;
    if (!is64Bit) return PluginCompatIssue.bit32;
    if (binaryArch == 'arm64' || binaryArch == 'x64') {
      return PluginCompatIssue.archUnsupported;
    }
    return PluginCompatIssue.unreadable;
  }

  /// 当前平台下是否支持加载与运行该插件。
  /// Windows 与 Linux 均已具备 32 位进程宿主桥（plugin_host_x86，
  /// 支持 32 位 VST2/VST3/CLAP 经隔离宿主加载），故两平台下 32 位插件
  /// 与 64 位同等对待（列表不灰显、显示「32 位」角标、可正常挂载）；
  /// 其它平台当前仅支持 64 位插件。
  ///
  /// 2026-12-07：不再靠 errorMessage 文本判定。旧实现用 errorMessage 的
  /// 子串匹配排除「外来平台」，而引擎文案一改就会静默失效——现在以
  /// [binaryPlatform] 这一离散事实为准，与文案解耦。
  bool get isSupported {
    if (isCompatible) return true;
    if (isForeignPlatform) return false;
    return !is64Bit && (PlatformProfile.isWindows || PlatformProfile.isLinux);
  }

  /// 复制并覆盖部分字段（厂商表填充 vendor 用）。
  PluginMetadata copyWith({
    String? vendor,
    bool? isCompatible,
    bool? is64Bit,
    String? errorMessage,
    String? binaryPlatform,
    String? binaryArch,
  }) => PluginMetadata(
    id: id,
    name: name,
    vendor: vendor ?? this.vendor,
    version: version,
    category: category,
    bundleName: bundleName,
    description: description,
    format: format,
    path: path,
    isCompatible: isCompatible ?? this.isCompatible,
    is64Bit: is64Bit ?? this.is64Bit,
    errorMessage: errorMessage ?? this.errorMessage,
    binaryPlatform: binaryPlatform ?? this.binaryPlatform,
    binaryArch: binaryArch ?? this.binaryArch,
    fromQuickScan: fromQuickScan,
  );
}

/// 插件不可加载的原因分类（2026-12-07）。
///
/// 这几类在引擎侧都可能表现为「不可加载」，但用户看到的原因必须不同：
/// 装错平台的包、装了 32 位包、架构与宿主不匹配、文件真的坏了是四件不同的事。
enum PluginCompatIssue {
  /// 可加载。
  none,

  /// 二进制属于其它平台（如 Windows 上扫到 Linux 的 .clap）。
  foreignPlatform,

  /// 本平台但只有 32 位，且位桥不可用。
  bit32,

  /// 本平台但架构与当前宿主不匹配（如 x64 宿主上的 ARM64 插件）。
  archUnsupported,

  /// 格式无法识别或文件损坏。
  unreadable,
}

/// 宿主当前激活状态
class PluginHostStatus {
  final bool hasActive;
  final bool bypassed;
  final int latency;
  final int processCalls;
  final double inRms;
  final double outRms;
  final double maxDiff;
  final int lastFrames;
  final PluginMetadata? plugin;
  final bool remoteMode;
  final bool remoteFailed;

  /// 逐槽故障闩锁（Part I Q1，引擎状态 JSON 的 fault 三字段；
  /// 旧引擎无此字段时缺省无故障）。fault 为真时 bypassed 已是
  /// 有效旁路（引擎单点合成），本字段只表成因：faultStage 为
  /// load/process，faultCategory 为 not_found/unreadable/
  /// load_failed/entry_missing/arch_mismatch/init_crash/
  /// process_crash 之一。呈现与恢复交互在 Q3 落位。
  final bool fault;
  final String faultStage;
  final String faultCategory;
  final int transportLatency;
  final int inputOverflows;
  final int outputOverflows;
  final int channels;
  final int mainInChannels;
  final int mainOutChannels;

  const PluginHostStatus({
    this.hasActive = false,
    this.bypassed = false,
    this.latency = 0,
    this.processCalls = 0,
    this.inRms = 0,
    this.outRms = 0,
    this.maxDiff = 0,
    this.lastFrames = 0,
    this.plugin,
    this.remoteMode = false,
    this.remoteFailed = false,
    this.fault = false,
    this.faultStage = 'none',
    this.faultCategory = 'none',
    this.transportLatency = 0,
    this.inputOverflows = 0,
    this.outputOverflows = 0,
    this.channels = 0xFF,
    this.mainInChannels = 2,
    this.mainOutChannels = 2,
  });

  static const empty = PluginHostStatus();

  factory PluginHostStatus.fromJson(Map<String, dynamic> json) {
    PluginMetadata? meta;
    if (json['plugin'] != null && json['plugin'] is Map) {
      meta = PluginMetadata.fromJson(
        Map<String, dynamic>.from(json['plugin'] as Map),
      );
    }
    final busInfo = json['busInfo'] as Map?;
    return PluginHostStatus(
      hasActive: json['hasActive'] as bool? ?? false,
      bypassed: json['bypassed'] as bool? ?? false,
      latency: (json['latency'] as num?)?.toInt() ?? 0,
      processCalls: (json['processCalls'] as num?)?.toInt() ?? 0,
      inRms: (json['inRms'] as num?)?.toDouble() ?? 0,
      outRms: (json['outRms'] as num?)?.toDouble() ?? 0,
      maxDiff: (json['maxDiff'] as num?)?.toDouble() ?? 0,
      lastFrames: (json['lastFrames'] as num?)?.toInt() ?? 0,
      plugin: meta,
      remoteMode: json['remoteMode'] as bool? ?? false,
      remoteFailed: json['remoteFailed'] as bool? ?? false,
      fault: json['fault'] as bool? ?? false,
      faultStage: json['faultStage'] as String? ?? 'none',
      faultCategory: json['faultCategory'] as String? ?? 'none',
      transportLatency: (json['transportLatency'] as num?)?.toInt() ?? 0,
      inputOverflows: (json['inputOverflows'] as num?)?.toInt() ?? 0,
      outputOverflows: (json['outputOverflows'] as num?)?.toInt() ?? 0,
      channels: (json['channels'] as num?)?.toInt() ?? 0xFF,
      mainInChannels: (busInfo?['mainInChannels'] as num?)?.toInt() ?? 2,
      mainOutChannels: (busInfo?['mainOutChannels'] as num?)?.toInt() ?? 2,
    );
  }

  Map<String, dynamic> toJson() => {
    'hasActive': hasActive,
    'bypassed': bypassed,
    'latency': latency,
    'processCalls': processCalls,
    'inRms': inRms,
    'outRms': outRms,
    'maxDiff': maxDiff,
    'lastFrames': lastFrames,
    'plugin': plugin?.toJson(),
    'remoteMode': remoteMode,
    'remoteFailed': remoteFailed,
    'fault': fault,
    'faultStage': faultStage,
    'faultCategory': faultCategory,
    'transportLatency': transportLatency,
    'inputOverflows': inputOverflows,
    'outputOverflows': outputOverflows,
    'channels': channels,
    'mainInChannels': mainInChannels,
    'mainOutChannels': mainOutChannels,
  };
}

/// 故障类别 token → 用户文案（引擎 PluginFaultCategory 的
/// name 串；未知 token 回退「加载失败」不空白）。
String pluginFaultCategoryText(AppLocalizations l10n, String category) {
  switch (category) {
    case 'not_found':
      return l10n.noticePluginFaultNotFound;
    case 'unreadable':
      return l10n.noticePluginFaultUnreadable;
    case 'arch_mismatch':
      return l10n.noticePluginFaultArchMismatch;
    case 'init_crash':
      return l10n.noticePluginFaultInitCrash;
    case 'process_crash':
      return l10n.noticePluginFaultProcessCrash;
    case 'entry_missing':
      return l10n.noticePluginFaultEntryMissing;
    default:
      return l10n.noticePluginFaultLoadFailed;
  }
}

/// 插入阶段定义与友好描述
abstract final class PluginInsertStage {
  static const preDsp = 0;
  static const preVendor = 1;
  static const postVendor = 2;
  static const postReverb = 3;
  static const postLimiter = 4;

  static const defaultStage = postReverb;

  /// 全部插入阶段（唯一枚举源；下拉等 UI 必须迭代本表，禁止手写列表）。
  static const List<int> values = [
    preDsp,
    preVendor,
    postVendor,
    postReverb,
    postLimiter,
  ];

  static String labelOf(int stage) {
    switch (stage) {
      case preDsp:
        return '输入前置 (Pre-DSP)';
      case preVendor:
        return '音效前置 (Pre-Vendor)';
      case postVendor:
        return '音效后置 (Post-Vendor)';
      case postReverb:
        return '混响后置 (Post-Reverb)';
      case postLimiter:
        return '总输出级 (Post-Limiter)';
      default:
        return '阶段 $stage';
    }
  }

  static String shortLabelOf(int stage) {
    switch (stage) {
      case preDsp:
        return 'Pre-DSP';
      case preVendor:
        return 'Pre-Vendor';
      case postVendor:
        return 'Post-Vendor';
      case postReverb:
        return 'Post-Reverb';
      case postLimiter:
        return 'Post-Limit';
      default:
        return 'Stage $stage';
    }
  }
}

/// 插件指令派发回调函数类型
