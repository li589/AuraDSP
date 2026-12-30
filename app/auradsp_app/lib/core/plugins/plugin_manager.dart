/*
 * plugin_manager.dart — AuraDSP 第三方插件管理器与状态中心（core/plugins）
 *
 * 2026-10-28 拆分：模型（PluginFormat/PluginMetadata/PluginHostStatus/
 * PluginInsertStage）独立为 plugin_models.dart；管理器方法按职责拆为
 * 5 个 part（slots / tables / events / cache / ab）。对外 API 与语义不变，
 * plugin_manager.dart 继续 export models，既有 import 只需改路径。
 */

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../engine/debug_log.dart';
import '../config.dart';
import '../error_sink.dart';
import '../io/document_store.dart';
import 'plugin_models.dart';
import 'text_collation.dart';
import '../../platform/platform_profile.dart';
import '../../l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart' show Locale;

export 'plugin_models.dart';

part 'plugin_manager_slots.dart';
part 'plugin_manager_tables.dart';
part 'plugin_manager_events.dart';
part 'plugin_manager_cache.dart';
part 'plugin_manager_ab.dart';

typedef PluginCommandSender = void Function(Map<String, dynamic> msg);

/// VB 按路编辑器目标路的「未选择」哨兵（state.vbPluginEditorGroup 初值）。
/// F-8（2026-10-23）：「全部」在 v3.3 已撤除，本常量只剩「未选」语义——
/// 原名 kVbRouteAll 会让调用方误以为存在「全部路」分支。凡把它当合法
/// group 传入（setSlotChannels/setSlotChannelsG 等）都属误用：range 断言
/// 以 [-1, 8) 为合法域，-2 会被拒。
const int kVbRouteUnselected = -2;

/// group 取值合法域断言（VB 多总线：-1=单引擎/无路，0..7=具体组）。
bool isValidPluginGroup(int group) => group >= -1 && group < 8;

/// 路径存在性判读（文件/目录/链接任一即可）。插件路径不总是普通文件：
/// VST3 在 Linux/Windows 上是目录型 bundle，`File(path).existsSync()`
/// 对目录恒返回 false——用它判存在会把每个 VST3 都误报「文件不存在」
/// （缓存被整批丢弃、加载失败文案误导）。凡判插件路径存在与否，一律走这里。
bool pluginPathExists(String path) =>
    path.isNotEmpty &&
    FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

/// 自动恢复只接受绝对路径（拒绝相对路径/CWD 注入）。
bool _isAbsolutePath(String path) {
  if (PlatformProfile.isWindows) {
    // RV22-APP-13：UNC 正斜杠形态 //server/share 同为绝对路径，
    // 只认反斜杠会误杀网络扫描根内的插件。
    return RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path) ||
        path.startsWith(r'\\') ||
        path.startsWith('//');
  }
  return path.startsWith('/');
}

/// RV22-APP-13：自动恢复可信的插件形态白名单。文件只认插件扩展名
/// （.vst3/.clap/.dll=VST2 Win/.so=VST2 Linux），目录只认 .vst3
/// bundle——根内任意文件（如 readme/脚本）不得送 pluginSlotLoad。
bool _hasPluginShape(String path, FileSystemEntityType resolvedType) {
  final lower = path.replaceAll('\\', '/').toLowerCase();
  if (resolvedType == FileSystemEntityType.directory) {
    return lower.endsWith('.vst3');
  }
  if (resolvedType != FileSystemEntityType.file) return false;
  return lower.endsWith('.vst3') ||
      lower.endsWith('.clap') ||
      lower.endsWith('.dll') ||
      lower.endsWith('.so');
}

/// [path] 是否位于任一根目录内（词法判定，根缺失/未启用时也成立——
/// RV22-APP-08 隐藏保留分类用，不作信任判定）。
bool pluginPathUnderAnyRoot(String path, List<String> roots) {
  for (final root in roots) {
    if (root.isEmpty) continue;
    if (PlatformProfile.pathKey(path) == PlatformProfile.pathKey(root)) {
      return true;
    }
    if (_isInsideDir(root, path)) return true;
  }
  return false;
}

/// [target] 是否位于 [root] 内（按路径段比较；Windows 不区分大小写）。
bool _isInsideDir(String root, String target) {
  String norm(String p) {
    var s = p.replaceAll('\\', '/');
    if (!s.endsWith('/')) s = '$s/';
    return PlatformProfile.pathKey(s);
  }

  return norm(target).startsWith(norm(root));
}

String _pathStem(String path) {
  final base = path.replaceAll('\\', '/').split('/').last;
  final dot = base.lastIndexOf('.');
  return dot > 0 ? base.substring(0, dot) : base;
}

/// A-10（2026-12-28）：解析目录型 .vst3 bundle 的内层二进制，口径与 native
/// `resolvePluginBundleBinary` 对齐（架构目录优先级、常规文件过滤、排序后
/// 优先与 bundle 同名 stem）。返回空串表示目录内没有可加载二进制。
String _resolvePluginBundleBinary(String bundlePath) {
  final hostArch = PlatformProfile.hostArch;
  final archDirs = PlatformProfile.isWindows
      ? (hostArch == 'arm64'
          ? const ['arm64-win', 'x86_64-win', 'x86-win']
          : hostArch == 'x86'
              ? const ['x86-win', 'x86_64-win', 'arm64-win']
              : const ['x86_64-win', 'x86-win', 'arm64-win'])
      : (PlatformProfile.isLinux || PlatformProfile.isAndroid)
          ? const ['x86_64-linux', 'i686-linux', 'i386-linux', 'x86-linux']
          : const <String>[];
  if (archDirs.isEmpty) return '';
  final bundleStem = _pathStem(bundlePath);
  for (final arch in archDirs) {
    final subDir = Directory(
      '$bundlePath${Platform.pathSeparator}Contents'
      '${Platform.pathSeparator}$arch',
    );
    if (!subDir.existsSync()) continue;
    final matches = <String>[];
    for (final e in subDir.listSync(followLinks: false)) {
      if (FileSystemEntity.typeSync(e.path) != FileSystemEntityType.file) {
        continue;
      }
      final lower = e.path.toLowerCase();
      final ok = PlatformProfile.isWindows
          ? lower.endsWith('.vst3')
          : (lower.endsWith('.so') || lower.endsWith('.vst3'));
      if (ok) matches.add(e.path);
    }
    if (matches.isEmpty) continue;
    matches.sort();
    var pick = matches.first;
    for (final m in matches) {
      if (_pathStem(m) == bundleStem) {
        pick = m;
        break;
      }
    }
    return pick;
  }
  return '';
}

/// A/B meta 落盘合并（APP1-09，纯函数）：文件结构为
/// {slots: {slot: {routeKey: {...}}}}，写本槽时保留同插件
/// 其它槽的 meta（旧实现只写当前槽且 route 键错位，重启
/// hasState 全丢）。
Map<String, dynamic> mergeAbMetaSlots(
  Map<String, dynamic>? existing,
  int slot,
  Map<String, dynamic> routeData,
) {
  final slots = <String, dynamic>{};
  final raw = existing?['slots'];
  if (raw is Map) {
    raw.forEach((k, v) {
      if (v is Map) slots['$k'] = Map<String, dynamic>.from(v);
    });
  }
  slots['$slot'] = routeData;
  return {'slots': slots};
}

/// journal 追加（APP1-33，纯函数）：多槽并发各记一条不互覆；
/// 同 pid+path+id 重写视为更新。
List<dynamic> journalAppend(List<dynamic> existing, Map<String, dynamic> entry,) {
  final out = existing.where((e) {
    if (e is! Map) return false;
    return !(e['pid'] == entry['pid'] &&
        e['path'] == entry['path'] &&
        e['id'] == entry['id']);
  }).toList();
  out.add(entry);
  return out;
}

/// journal 清除（APP1-11/33，纯函数）：只删本进程且 path 匹配
/// 的条目（path 为空删本进程全部），外国条目保留。
List<dynamic> journalRemoveOwn(List<dynamic> existing,
    {required int pid, String? path,}) {
  return existing.where((e) {
    if (e is! Map) return false;
    if (e['pid'] != pid) return true;
    if (path != null && path.isNotEmpty && e['path'] != path) return true;
    return false;
  }).toList();
}

/// 插件源文件身份（RV22-APP-13）：信任判定时解析出的真实路径 + 文件元数据。
///
/// 加载前重新解析并比较该身份，可发现检查通过后 symlink 被换目标或文件被
/// 替换的 TOCTOU；路径比较走 [PlatformProfile.pathKey]（Windows 不区分大小写）。
class PluginSourceIdentity {
  final String resolvedPath;
  final FileSystemEntityType type;
  final int size;
  final DateTime modified;
  final DateTime changed;
  final int mode;
  final String binaryPath;
  final int binarySize;
  final DateTime binaryModified;
  final DateTime binaryChanged;
  final int binaryMode;

  const PluginSourceIdentity({
    required this.resolvedPath,
    required this.type,
    required this.size,
    required this.modified,
    required this.changed,
    required this.mode,
    required this.binaryPath,
    required this.binarySize,
    required this.binaryModified,
    required this.binaryChanged,
    required this.binaryMode,
  });

  bool matches(PluginSourceIdentity other) =>
      PlatformProfile.pathKey(resolvedPath) ==
          PlatformProfile.pathKey(other.resolvedPath) &&
      type == other.type &&
      size == other.size &&
      modified == other.modified &&
      changed == other.changed &&
      mode == other.mode &&
      PlatformProfile.pathKey(binaryPath) ==
          PlatformProfile.pathKey(other.binaryPath) &&
      binarySize == other.binarySize &&
      binaryModified == other.binaryModified &&
      binaryChanged == other.binaryChanged &&
      binaryMode == other.binaryMode;
}

/// 插件管理器
class PluginManager extends ChangeNotifier {
  static const int kMaxSlots = 4;

  PluginCommandSender? _commandSender;

  /// UX-X-01：由 AppModel 同步（构造 + setLocale），通知/错误文案
  /// 按此 locale 走 l10n，不再硬编码中文。
  Locale locale = const Locale('zh');
  AppLocalizations get l10n => lookupAppLocalizations(locale);

  /// VB 多总线模式（Voicemeeter 每 8 声道一组独立引擎，route 0-7 各自
  /// 独立预设/Ch）。非 VB（单引擎 WASAPI/ASIO/VAIO）下 -1 是唯一合法路。
  ///
  /// F-3（2026-10-23）：VB 下 -1 **不是合法路**——桥按「单组 0」语义把它
  /// 落成 eng[0]，与 route 0 的独立预设互相覆盖（`_restoreAbAfterLoad`
  /// 恒含 -1 → 每次挂载/卸载自我强化污染 route 0）。故 VB 下 -1 路
  /// 既不落盘也不恢复（A1 报告原始建议）。由 AppModel 在构造/模式切换
  /// 时同步（setVbMultiBus）。
  bool _vbMultiBus = false;
  bool get vbMultiBus => _vbMultiBus;
  void setVbMultiBus(bool on) => _vbMultiBus = on;

  /// VB 当前可保存预设的生效路掩码（AppModel 注入，按 routeState 过滤
  /// 未就绪路，避免保存回执 rc=0 误报失败）。编辑器关闭/卸载收尾时
  /// 用它在所有生效路落盘，保证重挂恢复后每条监听路都保留调音。
  int Function()? vbRouteMaskProvider;

  /// sysapo 影子链模式（ModeCaps.pluginProcessing == apo 时为
  /// 真）：本地句柄只作编辑器影子（不发声），槽状态以 APO
  /// telemetry 为准（onApoPluginStatuses 合并），编辑器关闭
  /// 时收获影子状态发布到 APO。由 AppModel 随模式同步（与
  /// setVbMultiBus 同点位）。
  bool _apoShadow = false;
  bool get apoShadow => _apoShadow;
  void setApoShadow(bool on) => _apoShadow = on;

  /// 待用户决定的「预检超时」请求（2026-12-10）。宿主存活但查询 3s 没回，
  /// 不登记隔离，由 UI 弹基础选择框问「仍要尝试/取消」。extension
  /// （plugin_manager_tables.dart）不能加实例字段，故字段落主类，
  /// 读写方法放 extension 的 onPluginProbeTimeout/clearPendingProbeTimeout。
  ProbeTimeoutRequest? pendingProbeTimeout;

  List<PluginMetadata> _plugins = [];
  final List<PluginHostStatus> _slotStatuses = List.filled(
    kMaxSlots,
    PluginHostStatus.empty,
    growable: true,
  );

  /// 本地/桥路径摄入时检出的故障边沿（全面复审 S1，ENG-1）；
  /// 由状态层在 pluginSlotStatus 事件后取走并通知。
  final List<({int slot, String category})> _localFaultEdges = [];
  final List<int> _slotStages = List.filled(
    kMaxSlots,
    PluginInsertStage.defaultStage,
    growable: true,
  );
  final List<int> _slotChannels = List.filled(kMaxSlots, 0xFF, growable: true);

  /// setInsertStage 下发前的阶段值，用于引擎拒绝时回滚（乐观 UI + 回执纠正）
  final Map<int, int> _pendingStages = {};

  // ---- P1 按路记忆与路由锁定（v3.1/v3.2） ----
  /// 该槽插件编辑器是否打开（路由锁定依据）。事件驱动（EditorResult）+
  /// status 轮询 is_editor_open 兜底（用户直接点插件自带关闭按钮也能解锁）。
  final List<bool> _slotEditorOpen = List.filled(
    kMaxSlots,
    false,
    growable: true,
  );

  /// per-route Ch 记忆：[slot][group]，VB 每路独立（v3.2「包括选择的声道
  /// 也跟随通道记忆切换」）。非 VB 单引擎走 [_slotChannels]。
  /// F-7（2026-10-23）：Ch 乐观写入的待确认表（键 "slot|group" → 下发前值）。
  /// 回执 rc!=1 时回滚，避免引擎拒收后 UI 记忆与实际生效值长期不一致。
  final Map<String, int> _pendingChannels = {};

  final List<List<int>> _routeChannels = List.generate(
    kMaxSlots,
    (_) => List.filled(8, 0xFF),
  );

  /// 编辑器当前所在路由（-1=非 VB 单路；>=0=组号），用于关闭时记录来源。
  final List<int> _editorRoute = List.filled(kMaxSlots, -1, growable: true);

  // ---- 三动作引擎（2026-11-12，sysapo 影子编辑器会话） ----
  /// 自动应用开关（per slot，会话级：编辑器关闭即复位）。
  final List<bool> _editorAutoApply = List.filled(
    kMaxSlots,
    false,
    growable: true,
  );

  /// 本次编辑器会话的基线快照是否就绪（恢复动作可用性）。
  final List<bool> _editorBaselineReady = List.filled(
    kMaxSlots,
    false,
    growable: true,
  );

  /// 自动应用轮询（300ms）：任一槽满足「编辑器开 + 自动应用
  /// 开 + 影子模式」时运行，无满足者即停表。
  Timer? _editorAutoApplyTimer;

  /// 自动应用在途槽位（槽 → 下发时刻 ms）：上一轮收获回执未回前
  /// 不重复下发，避免慢插件把 isolate 侧按槽队列堆满（M17）。
  /// RV27-A-09：回执丢失（控制 worker 挂死/isolate 重启窗口）时
  /// 在途标记超时自愈清除，不再永久停发。
  final Map<int,int> _editorAutoApplyInFlight = {};

  /// 自动应用在途超时：超过此时长未收到收获回执即视为丢失，
  /// 清除标记允许下一轮重新下发（测试可缩短）。
  int editorAutoApplyInFlightTimeoutMs = 5000;

  int _selectedSlot = 0;

  List<String> _scanDirs = [];

  /// RV22-APP-08：全部已知扫描根（含未启用）。缓存条目位于未启用/
  /// 缺失根下时只隐藏不剔除——暂时禁用目录或外置盘未挂载不该把
  /// 缓存条目落盘清掉，重新启用后免全量重扫。信任判定仍只认
  /// [_scanDirs]（启用根）。
  List<String> _knownScanDirs = [];

  /// 未启用/缺失根下的缓存条目：不进 [_plugins] 展示，saveCache
  /// 时与可见条目一并落盘保留。
  List<PluginMetadata> _hiddenCacheEntries = [];

  /// RV22-APP-08：插件列表代际。扫描启动/结果落地/改扫描目录/
  /// loadCache 认领时推进；loadCache 完成时复验，被取代即作废，
  /// 不得按旧 scanDirs 判定覆盖扫描结果。
  int _pluginListGen = 0;
  bool _isScanning = false;
  String _filterFormat = 'all'; // 'all', 'vst3', 'clap', 'vst2'
  String _searchQuery = '';
  final Map<int, bool> _slotBusy = {};

  /// 忙态动作标记（UI 动画文案：'load' 加载中 / 'unload' 卸载中）。
  final Map<int, String> _slotBusyAction = {};

  /// 旁路切换在途标记（slot → 已下发的目标 bypass 值）。引擎状态回读
  /// 确认与请求一致后自动解除；10s 看门狗兜底（Zone12 级插件 setBypass
  /// 同步秒级返回，正常远小于此；超时即恢复可点，按轮询状态如实显示）。
  final Map<int, bool> _slotBypassPending = {};
  final Map<int, Timer> _bypassPendingTimers = {};

  /// 槽 busy 看门狗（APP1-17）：load/unload 无回执超时解楔，
  /// 防命令丢失/引擎无响应时槽位永久 busy。可调以便测试。
  Duration slotBusyTimeout = const Duration(seconds: 30);
  final Map<int, Timer> _slotBusyTimers = {};

  void armSlotBusyWatchdog(int slot) {
    _slotBusyTimers.remove(slot)?.cancel();
    _slotBusyTimers[slot] = Timer(slotBusyTimeout, () {
      if (_slotBusy[slot] == true) {
        _slotBusy[slot] = false;
        _slotBusyAction.remove(slot);
        _lastError = l10n.noticePluginOpTimeout;
        notifyListeners();
      }
    });
  }

  void clearSlotBusyWatchdog(int slot) =>
      _slotBusyTimers.remove(slot)?.cancel();
  String? _lastError;
  String? _lastNotice;
  int _lastScanCount = 0;

  /// 最近一次扫描是否为深扫（决定缓存里元数据的可信度，随信封落盘）。
  bool _lastScanDeep = false;

  /// C2：分块扫描进度。total<=0 表示尚未拿到总数（UI 走不确定态动画）。
  int _scanDone = 0;
  int _scanTotal = 0;
  int _scanFound = 0;
  bool _pdcEnabled = false;

  // --- 插件级预设数据（assets/presets/plugin_tables.json + config 增量） ---
  Map<String, String> _vendorTable = {};
  final List<String> _closeQuarantine = []; // 引擎跳过 removed()/release()（防关闭崩溃）
  final List<String> _openQuarantine = []; // 历史崩溃标记（仅提示，不阻止加载/打开）
  final List<LoadQuarantineEntry> _loadQuarantine = []; // 挂载崩溃隔离名单（P3：path+id 精确条目，阻止重复崩溃）
  /// P3：刚被隔离拦下的插件——同一插件连续第二次点「载入」即视为用户要求
  /// 强制尝试一次（不新造按钮，也不让误触直接绕过保护）。
  PluginMetadata? _lastBlockedByQuarantine;
  bool _tablesLoaded = false;
  Timer? _journalTimer;
  Timer? _journalBeatTimer;

  /// 编辑器打开后超过该时长未崩溃视为「打开成功」，从崩溃日志移除，
  /// 避免稳定编辑器的陈旧日志在无关崩溃后被误登记。
  static const int kOpenHealthyMs = 15000;

  static File _quarantineConfigFile() => File(
    ConfigManager.dataPath(
      'plugin_data${Platform.pathSeparator}editor_quarantine.json',
    ),
  );
  static File _editorJournalFile() => File(
    ConfigManager.dataPath(
      'plugin_data${Platform.pathSeparator}editor_journal.json',
    ),
  );
  static File _loadJournalFile() => File(
    ConfigManager.dataPath(
      'plugin_data${Platform.pathSeparator}load_journal.json',
    ),
  );
  static File _unloadJournalFile() => File(
    ConfigManager.dataPath(
      'plugin_data${Platform.pathSeparator}unload_journal.json',
    ),
  );

  bool isSlotBusy(int slot) => _slotBusy[slot] ?? false;
  String slotBusyAction(int slot) => _slotBusyAction[slot] ?? 'load';

  /// 旁路切换是否在途（已下发、引擎尚未回读确认）。UI 据此把旁路按钮
  /// 转切换动画并禁点（防连点、防与卸载竞态）。
  bool isSlotBypassPending(int slot) => _slotBypassPending.containsKey(slot);

  /// C3：引擎回执挂载/卸载进行中（异步任务的"提交成功→进行中"与"终态"两次翻转）。
  /// 用于 UI 在挂载/卸载期间显示忙态并禁用重复操作。
  void onPluginSlotBusy(int slot, bool busy) {
    if (slot < 0 || slot >= kMaxSlots) return;
    // 卸载终态回执：清除在途卸载日志（卸载崩溃学习环的正常收尾）。
    if (!busy) clearSlotBusyWatchdog(slot);
    if (!busy && _slotBusyAction[slot] == 'unload') {
      _journalPluginUnloaded();
    }
    _slotBusy[slot] = busy;
    notifyListeners();
  }

  PluginManager({PluginCommandSender? commandSender}) {
    _commandSender = commandSender;
  }
  // --- Getters ---
  List<PluginMetadata> get plugins => List.unmodifiable(_plugins);
  int get selectedSlot => _selectedSlot;
  List<String> get scanDirs => List.unmodifiable(_scanDirs);
  bool get isScanning => _isScanning;

  /// 会话/缓存自动恢复只接受用户已授权扫描根内的插件路径。
  ///
  /// 仅 `pluginPathExists` 不够：它会接受相对路径、`..`、外部 DLL 或指向
  /// 根外的符号链接。启动自动加载等于把可写数据文件变成原生代码执行面
  /// （2026-12-21 APP 高危）。这里先要求绝对路径，再把候选目标与各启用
  /// 扫描根都解析到真实路径后按路径段比较；根内链接到根内仍允许。
  ///
  /// RV22-APP-13：返回解析后的文件身份，供加载前 [verifyTrustedPluginSource]
  /// 重新解析并比较，缩小检查通过后 symlink 被换目标的 TOCTOU 窗口；
  /// 会话恢复还会把 resolvedPath + 身份传给音频 isolate 再复核（M10）。
  /// owner 2026-12-25 裁定 A：接受当前“verify + isolate 复核”的缩小窗口
  /// 方案；native 加载器在复核后仍跟随重解析点的残余窗口登记待定。
  Future<PluginSourceIdentity?> resolveTrustedPluginSource(String path) async =>
      _resolveTrustedPluginSourceSync(path);

  /// 加载前重新解析并比较文件 ID：路径仍可信且真实目标/元数据未变才放行。
  bool verifyTrustedPluginSource(String path, PluginSourceIdentity expected) {
    final now = _resolveTrustedPluginSourceSync(path);
    return now != null && now.matches(expected);
  }

  /// 会话恢复下发给音频 isolate 的已解析身份：加载侧按此复核后再加载，
  /// 避免只传原始路径时在 verify 与 native load 之间被 symlink 换目标。
  Map<String, Object?> trustedSourcePayload(PluginSourceIdentity identity) => {
    'resolvedPath': identity.resolvedPath,
    'binaryPath': identity.binaryPath,
    'isDirectory': identity.type == FileSystemEntityType.directory,
    'size': identity.size,
    'modifiedUs': identity.modified.microsecondsSinceEpoch,
    'changedUs': identity.changed.microsecondsSinceEpoch,
    'mode': identity.mode,
    'binarySize': identity.binarySize,
    'binaryModifiedUs': identity.binaryModified.microsecondsSinceEpoch,
    'binaryChangedUs': identity.binaryChanged.microsecondsSinceEpoch,
    'binaryMode': identity.binaryMode,
  };

  Future<bool> isTrustedPluginSource(String path) async =>
      _resolveTrustedPluginSourceSync(path) != null;

  PluginSourceIdentity? _resolveTrustedPluginSourceSync(String path) {
    try {
      if (path.isEmpty || !_isAbsolutePath(path)) return null;
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return null;
      final FileSystemEntity? entity = switch (type) {
        FileSystemEntityType.directory => Directory(path),
        FileSystemEntityType.link => Link(path),
        FileSystemEntityType.file => File(path),
        _ => null,
      };
      if (entity == null) return null;
      final target = entity.resolveSymbolicLinksSync();
      // RV22-APP-13：形态白名单按解析后真实路径判定（链接名伪装
      // 扩展名不算数）；根目录本身不是插件（严格在根内、不得等于根）。
      final resolvedType = FileSystemEntity.typeSync(target);
      if (!_hasPluginShape(target, resolvedType)) return null;
      for (final root in _scanDirs) {
        // 相对扫描根按 CWD 解析会让信任范围随启动目录漂移——
        // 相对根不参与信任判定（失败关闭），不猜它指哪里。
        if (root.isEmpty || !_isAbsolutePath(root)) continue;
        final dir = Directory(root);
        if (!dir.existsSync()) continue;
        final rootReal = dir.resolveSymbolicLinksSync();
        if (PlatformProfile.pathKey(target) ==
            PlatformProfile.pathKey(rootReal)) {
          continue;
        }
        if (_isInsideDir(rootReal, target)) {
          final stat = FileStat.statSync(target);
          if (stat.type == FileSystemEntityType.notFound) return null;
          var binaryPath = target;
          var binarySize = stat.size;
          var binaryModified = stat.modified;
          var binaryChanged = stat.changed;
          var binaryMode = stat.mode;
          if (stat.type == FileSystemEntityType.directory) {
            final resolvedBinary = _resolvePluginBundleBinary(target);
            if (resolvedBinary.isNotEmpty) {
              if (FileSystemEntity.typeSync(resolvedBinary) !=
                  FileSystemEntityType.file) {
                return null;
              }
              final binaryReal =
                  File(resolvedBinary).resolveSymbolicLinksSync();
              if (!_isInsideDir(target, binaryReal)) return null;
              final bstat = FileStat.statSync(resolvedBinary);
              if (bstat.type != FileSystemEntityType.file) return null;
              binaryPath = resolvedBinary;
              binarySize = bstat.size;
              binaryModified = bstat.modified;
              binaryChanged = bstat.changed;
              binaryMode = bstat.mode;
            } else {
              binaryPath = '';
              binarySize = 0;
              binaryModified = DateTime.fromMicrosecondsSinceEpoch(0);
              binaryChanged = DateTime.fromMicrosecondsSinceEpoch(0);
              binaryMode = 0;
            }
          }
          return PluginSourceIdentity(
            resolvedPath: target,
            type: stat.type,
            size: stat.size,
            modified: stat.modified,
            changed: stat.changed,
            mode: stat.mode,
            binaryPath: binaryPath,
            binarySize: binarySize,
            binaryModified: binaryModified,
            binaryChanged: binaryChanged,
            binaryMode: binaryMode,
          );
        }
      }
      return null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  /// 扫描进度：已处理候选数 / 候选总数 / 已发现插件数
  int get scanDone => _scanDone;
  int get scanTotal => _scanTotal;
  int get scanFound => _scanFound;
  String get filterFormat => _filterFormat;
  String get searchQuery => _searchQuery;
  String? get lastError => _lastError;
  String? get lastNotice => _lastNotice;
  int get lastScanCount => _lastScanCount;

  void clearNotice() {
    if (_lastNotice == null) return;
    _lastNotice = null;
    notifyListeners();
  }

  // 插槽状态读取
  PluginHostStatus getSlotStatus(int slot) {
    if (slot >= 0 && slot < kMaxSlots) return _slotStatuses[slot];
    return PluginHostStatus.empty;
  }

  int getSlotStage(int slot) {
    if (slot >= 0 && slot < kMaxSlots) return _slotStages[slot];
    return PluginInsertStage.defaultStage;
  }

  /// Ch 记忆按路由取值（P1-4）：
  /// [group] >= 0 = VB 具体路；-1 = 非 VB 单引擎（[_slotChannels]）。
  /// F-6（2026-10-23）：直接播种 VB 各路 Ch 记忆（会话恢复用——不下发
  /// 引擎，实际下发由 replay 路径逐路负责；避免恢复期多余命令）。
  void seedRouteChannels(int slot, List<int> masks) {
    if (slot < 0 || slot >= kMaxSlots) return;
    for (var g = 0; g < 8 && g < masks.length; g++) {
      _routeChannels[slot][g] = masks[g];
    }
  }

  int getSlotChannels(int? slot, {int group = -1}) {
    final s = slot ?? _selectedSlot;
    if (s < 0 || s >= kMaxSlots) return 0xFF;
    if (group >= 0 && group < 8) return _routeChannels[s][group];
    return _slotChannels[s];
  }

  bool isSlotActive(int slot) {
    final s = getSlotStatus(slot);
    return s.hasActive && s.plugin != null;
  }

  /// 该槽插件编辑器是否打开（P1-1 路由锁定依据）。
  bool isSlotEditorOpen(int slot) =>
      slot >= 0 && slot < kMaxSlots && _slotEditorOpen[slot];

  bool isSlotBypassed(int slot) => getSlotStatus(slot).bypassed;
  int getSlotLatency(int slot) => getSlotStatus(slot).latency;
  PluginMetadata? getSlotPlugin(int slot) => getSlotStatus(slot).plugin;

  // 映射当前选中槽位（向后兼容单槽访问）
  PluginHostStatus get hostStatus => getSlotStatus(_selectedSlot);
  bool get hasActivePlugin => isSlotActive(_selectedSlot);
  bool get isBypassed => isSlotBypassed(_selectedSlot);
  int get currentLatency => getSlotLatency(_selectedSlot);
  PluginMetadata? get activePlugin => getSlotPlugin(_selectedSlot);
  int get currentStage => getSlotStage(_selectedSlot);

  int get countAll => _plugins.length;
  int get countVst3 =>
      _plugins.where((p) => p.format == PluginFormat.vst3).length;
  int get countClap =>
      _plugins.where((p) => p.format == PluginFormat.clap).length;

  /// 预留格式计数（驱动未实现时恒 0，分类按钮照常显示占位）。
  int get countVst2 =>
      _plugins.where((p) => p.format == PluginFormat.vst2).length;
  int get countAu =>
      _plugins.where((p) => p.format == PluginFormat.au).length;
  int get countLv2 =>
      _plugins.where((p) => p.format == PluginFormat.lv2).length;

  /// 厂商分组（2026-10-28）：厂商按字典序（大小写/变音折叠 + 自然序），
  /// 组内插件按名称同序；未知厂商（空串键）固定沉底。
  Map<String, List<PluginMetadata>> get pluginGroups {
    final map = <String, List<PluginMetadata>>{};
    for (final p in filteredPlugins) {
      final key = TextCollation.vendorKey(p.vendor);
      map.putIfAbsent(key, () => <PluginMetadata>[]).add(p);
    }
    for (final list in map.values) {
      list.sort((a, b) => TextCollation.comparePluginNames(
            a.name,
            b.name,
            a.path,
            b.path),);
    }
    final keys = map.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
        return TextCollation.compare(a, b);
      });
    return <String, List<PluginMetadata>>{
      for (final k in keys) k: map[k]!
    };
  }

  /// 过滤后的插件列表
  List<PluginMetadata> get filteredPlugins {
    var list = _plugins;
    if (_filterFormat == 'vst3') {
      list = list.where((p) => p.format == PluginFormat.vst3).toList();
    } else if (_filterFormat == 'clap') {
      list = list.where((p) => p.format == PluginFormat.clap).toList();
    } else if (_filterFormat == 'vst2') {
      list = list.where((p) => p.format == PluginFormat.vst2).toList();
    }

    final q = _searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where((p) {
        return p.name.toLowerCase().contains(q) ||
            p.vendor.toLowerCase().contains(q) ||
            p.category.toLowerCase().contains(q) ||
            p.path.toLowerCase().contains(q);
      }).toList();
    }
    return list;
  }

  // --- UI 控制操作 ---
  void selectSlot(int slot) {
    if (slot >= 0 && slot < kMaxSlots && _selectedSlot != slot) {
      _selectedSlot = slot;
      notifyListeners();
    }
  }

  void setFilterFormat(String format) {
    if (_filterFormat != format) {
      _filterFormat = format;
      notifyListeners();
    }
  }

  void setSearchQuery(String query) {
    if (_searchQuery != query) {
      _searchQuery = query;
      notifyListeners();
    }
  }

  // 自定义扫描目录管理
  /// 同步「参与扫描」的目录（调用方已按 enabled 过滤；内置目录恒在其中）。
  void setScanDirs(List<String> dirs) {
    if (!_sameStringList(_scanDirs, dirs)) {
      _scanDirs = List.from(dirs);
      _pluginListGen++; // RV22-APP-08：作废在途 loadCache 的旧判定
    }
    notifyListeners();
  }

  /// 同步全部已知扫描根（含未启用，RV22-APP-08 隐藏保留分类用）。
  void setKnownScanDirs(List<String> dirs) {
    if (!_sameStringList(_knownScanDirs, dirs)) {
      _knownScanDirs = List.from(dirs);
      _pluginListGen++;
    }
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// C2：分块扫描进度回执。扫描过程中被反复调用，UI 据此显示确定性进度；
  /// 列表同时在 onPluginList/渐进 get_all 中刷新。
  void onPluginScanProgress(int done, int total, int found) {
    _scanDone = done;
    _scanTotal = total;
    _scanFound = found;
    notifyListeners();
  }

  /// 启动扫描（支持快扫、深扫与多目录聚合）
  void scan({String dir = '', bool deep = false}) {
    _pluginListGen++; // RV22-APP-08：扫描启动即作废在途 loadCache
    _isScanning = true;
    _scanDone = 0;
    _scanTotal = 0;
    _scanFound = 0;
    _lastScanDeep = deep;
    _lastError = null;
    notifyListeners();

    final allDirs = <String>[];
    if (dir.isNotEmpty) allDirs.add(dir);
    for (final cd in _scanDirs) {
      if (!allDirs.contains(cd) && Directory(cd).existsSync()) {
        allDirs.add(cd);
      }
    }

    _commandSender?.call({
      'cmd': 'pluginScan',
      'dir': dir,
      // 2026-10-28 修复：**恒发** dirs（含空表）。旧实现空表发 null，isolate
      // 回落到引擎的「默认目录兜底」——用户把勾选全部取消后仍能扫出插件。
      // 空表由 isolate 转成显式空哨兵（见 audio_slots.dart）。
      'dirs': allDirs,
      'deep': deep,
    });
  }

  /// 请求刷新插件全量列表
  void refreshList() {
    _commandSender?.call({'cmd': 'pluginGetAll'});
  }

  // --- A/B 预设槽状态（方法见 part: plugin_manager_ab.dart） ---

  /// 每 (slot, route) 的激活槽：'$slot|$route' -> 'A' | 'B'。
  final Map<String, String> _abActive = {};

  /// 每槽元数据：'$slot|$route|$ab' -> {hasState, source, chMask}。
  /// source: 'custom' | 'inherit:r{route}:{A|B}'。
  final Map<String, Map<String, dynamic>> _abMeta = {};

  /// 各槽预设归属的插件 id（换插件即换预设库）。
  final List<String?> _abPluginId =
      List.filled(kMaxSlots, null, growable: true,);

  /// 内部通知代理：part 扩展里直接调 notifyListeners 会触发
  /// invalid_use_of_protected_member（Flutter 元数据限制），统一走这里。
  void _notify() => notifyListeners();

  @override
  void dispose() {
    _editorAutoApplyTimer?.cancel();
    _editorAutoApplyTimer = null;
    _editorAutoApplyInFlight.clear();
    _journalTimer?.cancel();
    _journalTimer = null;
    _journalBeatTimer?.cancel();
    _journalBeatTimer = null;
    for (final t in _bypassPendingTimers.values) {
      t.cancel();
    }
    _bypassPendingTimers.clear();
    for (final t in _slotBusyTimers.values) {
      t.cancel();
    }
    _slotBusyTimers.clear();
    super.dispose();
  }
}
