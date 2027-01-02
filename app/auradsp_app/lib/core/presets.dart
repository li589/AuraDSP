/*
 * presets.dart — AuraDSP 预设系统 v4
 *
 * 规范：统一 Schema v4，区分出厂预设 (只读) 与用户预设。
 * 覆盖全部 8 大效果卡片完整参数（包含交互式 EQ 曲线、低音谐波、电子管饱和度等）。
 * 存储路径：ConfigManager.dataDir/presets/（S5b 起用户数据根）
 */

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import 'config.dart';
import 'defaults/defaults_layer.dart';
import 'io/document_store.dart';
import 'io/resource_gate.dart';
import 'param_schema.dart';
import 'state.dart';

import 'error_sink.dart';
import '../engine/debug_log.dart';

/// Parse only finite integral versions; never truncate a fractional value.
int? _parseIntegralVersion(Object? value) {
  if (value is! num || !value.isFinite || value != value.truncateToDouble()) {
    return null;
  }
  return value.toInt();
}

class AuraPreset {
  final int schemaVersion;
  final String name;
  final String category;
  final String description;
  final String author;
  final String createdAt;
  final bool isFactory;
  final Map<String, dynamic> params;

  AuraPreset({
    this.schemaVersion = PresetLibrary.schemaVersionCurrent,
    required this.name,
    this.category = 'General',
    this.description = '',
    this.author = 'AuraDSP',
    required this.createdAt,
    this.isFactory = false,
    required this.params,
  });

  factory AuraPreset.fromJson(Map<String, dynamic> json) {
    return AuraPreset(
      schemaVersion: _parseIntegralVersion(json['schemaVersion']) ?? 1,
      name: (json['name'] as String?) ?? 'Unnamed',
      category: (json['category'] as String?) ?? 'General',
      description: (json['description'] as String?) ?? '',
      author: (json['author'] as String?) ?? 'User',
      createdAt: (json['createdAt'] as String?) ?? DateTime.now().toIso8601String(),
      isFactory: (json['isFactory'] as bool?) ?? false,
      params: (json['parameters'] as Map<String, dynamic>?) ??
          (json['params'] as Map<String, dynamic>?) ??
          {},
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'name': name,
        'category': category,
        'description': description,
        'author': author,
        'createdAt': createdAt,
        'isFactory': isFactory,
        'parameters': params,
      };
}

abstract final class PresetLibrary {
  /// A-07（AND-17）：调试卡生成的无效果器参数预设名与非法曲线值。
  /// 该曲线含 nan token，引擎 set_arbmag_string 会以 E_PARAM 拒绝；HAL 把
  /// 它记入拒绝账目，RESET/换率重放时计入 replayFailed 并发布
  /// degraded(replay_failed)。用户可在任意响应均衡里清除曲线后恢复。
  static const String invalidParamTestPresetName = 'A-07 invalid-param preset';
  static const String invalidParamTestCurve = 'GraphicEQ: 20 0; 1000 nan; 20000 0';

  static String get baseDir =>
      '${ConfigManager.dataDir}${Platform.pathSeparator}presets';
  static String get factoryDir =>
      '$baseDir${Platform.pathSeparator}factory';
  static String get userDir =>
      '$baseDir${Platform.pathSeparator}user';

  /// 出厂预设资产清单（assets/presets/factory/）。代码中不存任何预设内容，
  /// 只存文件名索引；内容一律来自 JSON 资产（2026-10-16 决策）。
  ///
  /// 注意：pubspec 按**目录**打包该资产，故清单与目录是两套真相——只往目录
  /// 放文件而不登记，编译仍通过但永不落盘（静默不出现）。两侧一致性由
  /// `test/preset_defaults_contract_test.dart` 门禁钉住。
  static const List<String> _factoryAssetFiles = [
    'Pop Vocal Clarity.json',
    'Rock Bass Impact.json',
    'Symphonic Concert Hall.json',
    'Vintage Vinyl Tube.json',
    'V-Shape Smile Hi-Fi.json',
    'Studio Flat Monitor.json',
    'Vocal Glue.json',
    'Master Bus Control.json',
    'Dynamic Tone Control.json',
    'Immersive Acoustic Stage.json',
    'Bus Compressor Glue.json',
    'Bass Mono Focus.json',
    // 2026-12-04：全局归零（全效果关闭 + 参数回中性），纯直通起点。
    'All Effects Off.json',
  ];

  static final Map<String, String> _factoryAssetCache = {};
  static String? _defaultsJson;

  /// 出厂预设资产清单的只读视图（供一致性门禁比对目录内容）。
  static List<String> get factoryAssetFiles =>
      List.unmodifiable(_factoryAssetFiles);

  /// 当前预设 schema 版本（`snapshot` 写入、公共读取闸门的唯一真源）。
  ///
  /// 新-only 契约：`importFromFile` 与 `listAll` 的所有扫描只接受 v4，
  /// 更低和更高版本均拒绝；不提供旧 schema 迁移器。
  static const int schemaVersionCurrent = 4;

  /// 预载出厂预设与默认基线资产（异步）。rootBundle 仅提供异步 API，
  /// 而 ensureInitialized/apply 在同步路径上——故 main 启动时预载一次
  /// 进内存缓存，同步路径直接消费。未预载时 ensureInitialized 跳过写盘、
  /// apply 退化为「原样应用」（不合并基线）。
  static Future<void> preloadFactoryAssets() async {
    for (final f in _factoryAssetFiles) {
      try {
        _factoryAssetCache[f] =
            await rootBundle.loadString('assets/presets/factory/$f');
      } catch (e, st) { swallow(e, st); }
    }
    try {
      _defaultsJson = await rootBundle.loadString('assets/presets/defaults.json');
    } catch (e, st) { swallow(e, st); }
  }

  /// 确保出厂预设目录及文件已初始化。
  /// 版本化写盘：磁盘文件与资产内容**不一致即重写**——修复旧版
  /// 「只在文件不存在时写、出厂预设永远无法热更新」缺陷。
  static void ensureInitialized({bool loadBundledAssets = true}) {
    try {
      final fDir = Directory(factoryDir);
      if (!fDir.existsSync()) fDir.createSync(recursive: true);
      final uDir = Directory(userDir);
      if (!uDir.existsSync()) uDir.createSync(recursive: true);

      if (loadBundledAssets && _factoryAssetCache.isEmpty) {
        for (final name in _factoryAssetFiles) {
          final diskFile = File('assets/presets/factory/$name');
          if (diskFile.existsSync()) {
            final read = ResourceGate.readText(diskFile.path);
            if (read.ok) _factoryAssetCache[name] = read.text!;
          }
        }
      }
      // 资产未预载只跳过「写入编译资产」这一段，默认层（安装包第二
      // 分发面）仍必须同步；不能因 rootBundle 失败让两套分发面一起失效。
      if (_factoryAssetCache.isNotEmpty) {
        for (final name in _factoryAssetFiles) {
          final content = _factoryAssetCache[name];
          if (content == null) continue;
          final f = File(
              '$factoryDir${Platform.pathSeparator}${_safeFileName(name)}');
          if (f.existsSync()) {
            final read = ResourceGate.readText(f.path);
            if (read.ok && read.text == content) continue; // 一致，跳过
          }
          f.writeAsStringSync(content);
        }
      }

      // 默认层预设（资源计划 Part D）：安装目录 defaults/presets/
      // 是出厂预设的第二分发面，与资产同一内容同步口径；同名冲
      // 突时默认层在后写入即为准（分发面比编译资产新）。随后做
      // 对账删除：factory 目录由应用全权管理，其中既非资产清单
      // 亦非当前默认层清单的 .json = 已下架的出厂预设，删除以
      // 免旧版残留（仅默认层在场时启用：开发态无默认层，factory
      // 目录可能有测试/历史内容，不动）。
      final defaultsPresets = DefaultsLayer.presetFiles();
      for (final e in defaultsPresets.entries) {
        final f = File(
            '$factoryDir${Platform.pathSeparator}${_safeFileName(e.key)}');
        if (f.existsSync()) {
          final read = ResourceGate.readText(f.path);
          if (read.ok && read.text == e.value) continue;
        }
        f.writeAsStringSync(e.value);
      }
      if (DefaultsLayer.presetsPresent) {
        final expected = <String>{
          for (final n in _factoryAssetFiles) _safeFileName(n),
          for (final n in defaultsPresets.keys) _safeFileName(n),
        };
        for (final f in DocumentStore.listJsonFiles(factoryDir)) {
          if (!expected.contains(f.uri.pathSegments.last)) {
            try {
              f.deleteSync();
            } catch (e, st) {
              swallow(e, st);
            }
          }
        }
      }
    } catch (e, st) { swallow(e, st); }
  }

  static String _safeFileName(String name) {
    return name
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_')
        .toLowerCase();
  }

  /// 名称的稳定短哈希（FNV-1a 32 位 → 8 位十六进制），仅用于文件名去碰撞。
  static String _fnv1a(String text) {
    var h = 0x811c9dc5;
    for (final c in text.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static String _nameHash(String name) => _fnv1a(name);

  /// 定位某个预设名对应的全部用户落盘文件（不含 factory 目录）。
  ///
  /// 文件名来自 [_safeFileName]，而它**会碰撞**（`My Song` 与 `My_Song` 都得到
  /// `my_song.json`）——所以不能只凭文件名判断，必须读回 JSON 里的 name 对账。
  /// 这里直接扫目录而不是枚举猜测候选名：哈希/序号避让后的文件名仍可命中，
  /// 也不会因历史形态（根目录 v1）漏找。
  static List<File> _userPresetFiles(String name) {
    final out = <File>[];
    for (final dir in <String>[userDir, baseDir]) {
      for (final f in DocumentStore.listJsonFiles(dir)) {
        final read = DocumentStore.readJson(f.path);
        // APP-25（2026-12-21）：只按顶层 name 对账会把同名的非预设 JSON
        // （配置/会话/第三方工具落盘的文件）也当成预设——delete 删全部匹配、
        // save 覆盖第一个。必须同时具备预设形态才进入该集合。
        if (read.ok &&
            read.data!['name'] == name &&
            _isPresetShaped(read.data!)) {
          out.add(f);
        }
      }
    }
    return out;
  }

  /// 预设形态判定（RV22-APP-18 收紧）：顶层 `name` 为非空字符串、
  /// `parameters` / `params` 为对象（空对象也算——存量空 params 预设
  /// 必须能被 list/delete/save 看见），且带整数 `schemaVersion` 或
  /// params 含已知节名。同名第三方 JSON 只带 name+任意 params 不再
  /// 被 delete 全删 / save 覆盖。[listAll] 根目录扫描与
  /// [_userPresetFiles] 共用同一口径。
  static bool _isPresetShaped(Map<String, dynamic> json) {
    final name = json['name'];
    final params = json['parameters'] ?? json['params'];
    if (name is! String || name.isEmpty || params is! Map) return false;
    if (_parseIntegralVersion(json['schemaVersion']) != null) return true;
    final knownSections = {
      for (final s in ParamRegistry.sections) s.name,
    };
    return params.keys.any(knownSections.contains);
  }

  static File? _findUserPresetFile(String name) {
    final files = _userPresetFiles(name);
    return files.isEmpty ? null : files.first;
  }

  /// 为新预设分配一个绝不覆盖既有文件的路径：首选归一化名；被占用则
  /// 加名称哈希；仍被占用则继续加序号（后续靠名字对账定位，文件名不再重要）。
  static String _uniqueUserPresetPath(String name) {
    final sep = Platform.pathSeparator;
    final base = _safeFileName(name);
    final candidate0 = '$userDir$sep$base.json';
    if (!File(candidate0).existsSync()) return candidate0;
    final hash = '${base}_${_nameHash(name)}';
    final candidate1 = '$userDir$sep$hash.json';
    if (!File(candidate1).existsSync()) return candidate1;
    for (var i = 2; ; i++) {
      final candidate = '$userDir$sep$hash$i.json';
      if (!File(candidate).existsSync()) return candidate;
    }
  }

  /// 同名去重用的可用名称：`Name` → `Name (2)` → `Name (3)` …
  /// 后缀是纯数字，语言无关（不需要 l10n 词条）。
  static String _uniqueUserName(String base) {
    final taken = <String>{};
    for (final p in listAll()) {
      // 出厂名也占用同一命名空间：否则用户/导入预设可与出厂同名，
      // activePresetName 只按名字比较会让两行同时高亮、删除也产生歧义。
      taken.add(p.name.toLowerCase());
    }
    if (!taken.contains(base.toLowerCase())) return base;
    for (var i = 2; i < 1000; i++) {
      final cand = '$base ($i)';
      if (!taken.contains(cand.toLowerCase())) return cand;
    }
    return '$base (${DateTime.now().millisecondsSinceEpoch})';
  }

  /// 保存前解析实际落盘名：已有同名用户预设 → 覆盖语义，保留原名；
  /// 仅与出厂预设同名 → 自动追加 `(2)`/`(3)`，绝不制造两个同名项。
  static String resolveSaveName(String name) {
    if (_findUserPresetFile(name) != null) return name;
    return _uniqueUserName(name);
  }

  /// 按目录强制预设阵营身份：文件内容里的 `isFactory` 不可靠（导出/手工
  /// 拷贝会把工厂标志带进用户目录）。factory 目录恒为 true，其余恒为 false。
  static AuraPreset _withRole(AuraPreset p, {required bool isFactory}) {
    if (p.isFactory == isFactory) return p;
    return AuraPreset(
      schemaVersion: p.schemaVersion,
      name: p.name,
      category: p.category,
      description: p.description,
      author: p.author,
      createdAt: p.createdAt,
      isFactory: isFactory,
      params: p.params,
    );
  }

  /// 获取所有预设（出厂预设排在前，用户预设排在后）
  static List<AuraPreset> listAll() {
    ensureInitialized();
    final list = <AuraPreset>[];

    // 读取出厂预设
    try {
      for (final f in DocumentStore.listJsonFiles(factoryDir)) {
        try {
          final read = DocumentStore.readJson(f.path);
          if (!read.ok) continue;
          final preset = AuraPreset.fromJson(read.data!);
          if (preset.schemaVersion == schemaVersionCurrent) {
            list.add(_withRole(preset, isFactory: true));
          }
        } catch (e, st) {
          // SES-5：单文件结构畸形只跳过本文件，不中断整目录扫描。
          swallow(e, st);
        }
      }
    } catch (e, st) { swallow(e, st); }

    // 读取用户预设
    try {
      for (final f in DocumentStore.listJsonFiles(userDir)) {
        try {
          final read = DocumentStore.readJson(f.path);
          if (read.ok) {
            final json = read.data!;
            final rawVersion = _parseIntegralVersion(json['schemaVersion']);
            if (rawVersion == schemaVersionCurrent) {
              list.add(_withRole(AuraPreset.fromJson(json), isFactory: false));
            } else if (rawVersion != null && rawVersion < schemaVersionCurrent) {
              // 旧版（v1–v3）：无存量用户，直接清理（用户裁定不迁移）。
              _deleteLegacyPresetFile(f);
            } else {
              // 未来版本 / 版本字段畸形：不猜语义、不删除数据，改名隔离。
              _quarantineCorruptUserPreset(f);
            }
          } else {
            // 损坏的用户预设（2026-11-08 审计·预设低4）：旧实现静默
            // 跳过，坏文件永久留在目录里、UI 无痕、每次启动重复扫。
            // 对齐 config.json 的 APP-01 口径：改名隔离留证、不再重扫。
            _quarantineCorruptUserPreset(f);
          }
        } catch (e, st) {
          // SES-5：JSON 合法但结构畸形（fromJson 强转失败）与语法
          // 损坏同口径隔离——此前异常被目录级 catch 吞掉，坏文件
          // 永久留置、每次启动重复中招且中断其后文件的扫描。
          swallow(e, st);
          _quarantineCorruptUserPreset(f);
        }
      }
    } catch (e, st) { swallow(e, st); }

    // 兼顾历史 v1 存放于根目录的旧预设。
    // 2026-10-31 审查修复：根目录同时住着 config.json / session_state.json /
    // file_paths.json，旧实现把**所有** *.json 当预设 → 生成删不掉的
    // "Unnamed" 幽灵条目，点一下 params 为空 → 全量复写 = 静默恢复出厂。
    // 只接受「有 name + parameters/params」的预设形态。
    try {
      for (final f in DocumentStore.listJsonFiles(baseDir)) {
        try {
          final read = DocumentStore.readJson(f.path);
          if (!read.ok) continue;
          final json = read.data!;
          if (!_isPresetShaped(json)) {
            continue; // 非预设文件（配置文件/会话/路径记忆等）
          }
          final preset = AuraPreset.fromJson(json);
          final rawVersion = _parseIntegralVersion(json['schemaVersion']);
          if (rawVersion == schemaVersionCurrent) {
            list.add(_withRole(preset, isFactory: false));
          } else if (rawVersion != null && rawVersion < schemaVersionCurrent) {
            _deleteLegacyPresetFile(f);
          } else {
            // 根目录混住配置文件：只隔离预设形态的未来/畸形版本，
            // 非预设形态已在上方形状检查处跳过。
            _quarantineCorruptUserPreset(f);
          }
        } catch (e, st) {
          // SES-5：根目录同口径逐文件隔离（根目录混住配置文件，
          // 只跳过不隔离改名）。
          swallow(e, st);
        }
      }
    } catch (e, st) { swallow(e, st); }

    // 顺序确定性（2026-10-28）：listSync 给的是文件系统序，增删文件后会漂，
    // 预设 chip 的位置随之跳变。出厂在前、用户在后，各自按名称不区分大小写。
    list.sort((a, b) {
      if (a.isFactory != b.isFactory) return a.isFactory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  /// SES-3：删除旧版预设文件（用户裁定不保留）。删除失败只留痕，
  /// 不中断扫描——下次扫描会再试。
  static void _deleteLegacyPresetFile(File f) {
    try {
      f.deleteSync();
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 坏用户预设隔离：改名为 `<原名>.corrupt-<毫秒戳>`（后缀不再是
  /// .json，listJsonFiles 不会再扫到）。隔离失败只记吞异常，不阻塞
  /// 列表加载——与 ConfigManager 对 config.json 的处理同口径。
  static void _quarantineCorruptUserPreset(File f) {
    try {
      f.renameSync('${f.path}.corrupt-'
          '${DateTime.now().millisecondsSinceEpoch}');
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 保存为用户预设。
  ///
  /// 落盘名由名称归一化而来，而归一化会碰撞（`My Song` / `My_Song` →
  /// 同一个 `my_song.json`）。故：① 先按**内容对账**找已存在的同名预设，
  /// 命中即原地覆盖；② 没找到但首选文件名已被别的预设占用 → 追加名称短哈希，
  /// 绝不静默覆盖他人数据。
  static bool saveUserPreset(AuraPreset preset) {
    if (preset.name.trim().isEmpty) return false;
    try {
      final existing = _findUserPresetFile(preset.name);
      final String path;
      if (existing != null) {
        path = existing.path;
      } else {
        path = _uniqueUserPresetPath(preset.name);
      }
      return ConfigManager.writeJsonFile(path, preset.toJson());
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 删除预设（仅限用户预设，出厂预设禁止删除）
  static bool deletePreset(AuraPreset preset) {
    if (preset.isFactory) return false;
    try {
      final files = _userPresetFiles(preset.name);
      if (files.isEmpty) return false;
      var deleted = false;
      for (final f in files) {
        try {
          f.deleteSync();
          deleted = true;
        } catch (e, st) {
          swallow(e, st);
        }
      }
      return deleted;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 导出预设为文件
  static bool exportToFile(AuraPreset preset, String destPath) {
    try {
      return ConfigManager.writeJsonFile(destPath, preset.toJson());
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 从外部文件导入预设。
  ///
  /// 两道闸门：
  /// - **版本闸门**：只接受当前 schema v4；更低和更高版本的语义都不属于
  ///   本版本，直接返回 null，不做迁移；
  /// - **同名不覆盖**：导入是外部来源，覆盖用户已有预设属数据丢失，改名加序号。
  static AuraPreset? importFromFile(String srcPath) {
    try {
      final read = DocumentStore.readJson(srcPath);
      if (!read.ok) return null;
      // APP1-45（2026-12-28）：导入闸与列表闸同口径——列表只认「有 name +
      // parameters/params」。源文件没给名字时 fromJson 会补 'Unnamed'，
      // 落盘后是一个点一下就全量恢复默认的条目（误导入空文件的后果）；
      // 只有空白名的同理（保存侧虽拒收，但口径应在这里说清）。
      final src = read.data!;
      final rawName = src['name'];
      if (rawName is! String || rawName.trim().isEmpty) return null;
      final preset = AuraPreset.fromJson(src);
      if (preset.schemaVersion != schemaVersionCurrent) {
        return null;
      }
      // 空 params 是合法形态：应用走 fullRewrite 合并默认，等于「一键恢复
      // 默认」。但它同时也是误导入空文件清掉全部调音的入口，留一条日志。
      if (preset.params.isEmpty) {
        dbgLog('[PresetLibrary] import: "${preset.name}" has empty params '
            '(applying it resets every section to defaults)');
      }
      // 导入后存入用户预设（出厂同名不受影响：出厂只读，改名只针对用户侧）
      final userPreset = AuraPreset(
        schemaVersion: schemaVersionCurrent,
        name: _uniqueUserName(preset.name),
        category: preset.category,
        description: preset.description,
        author: preset.author.isEmpty ? 'Imported' : preset.author,
        createdAt: DateTime.now().toIso8601String(),
        isFactory: false,
        params: preset.params,
      );
      return saveUserPreset(userPreset) ? userPreset : null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  /* ---- 全量快照与应用 ---- */

  static AuraPreset snapshot(
    AppModel m, {
    required String name,
    String category = 'Custom',
    String description = '',
  }) {
    final paramsMap = <String, dynamic>{};

    for (final section in ParamRegistry.sections) {
      // 会话级参数（sessionOnly，如 routing 的设备端点/ASIO 配置）不入预设：
      // 它们只随 SessionMemory 走（该文件有同名的显式字段持久化），避免
      // 「载入预设 → 用户的输出设备/ASIO 设置被清空并落盘」。
      if (_isSessionOnlySection(section)) continue;
      final secMap = <String, dynamic>{};
      for (final spec in section.specs) {
        if (!spec.isPresetSerializable) continue;
        if (spec.isSessionOnly) continue;
        final val = spec.read(m);
        if (spec.subSection != null) {
          final subMap = secMap.putIfAbsent(
              spec.subSection!, () => <String, dynamic>{});
          subMap[spec.key] = val is List ? List.of(val) : val;
        } else {
          secMap[spec.key] = val is List ? List.of(val) : val;
        }
      }
      if (section.customSnapshot != null) {
        section.customSnapshot!(m, secMap);
      }
      if (secMap.isNotEmpty) {
        paramsMap[section.name] = secMap;
      }
    }

    if (m.graphOrder != null) {
      paramsMap['chainOrder'] = m.graphOrder;
    }

    return AuraPreset(
      schemaVersion: schemaVersionCurrent,
      name: name,
      category: category,
      description: description,
      author: 'User',
      createdAt: DateTime.now().toIso8601String(),
      isFactory: false,
      params: paramsMap,
    );
  }

  /// 应用预设。2026-10-16 语义定版：
  /// - fullRewrite=true（全局预设，默认）：**全部复写**——预设未携带的
  ///   节/键一律取默认基线值，取代旧「缺节不碰」合并语义；
  /// - fullRewrite=false（效果器自有预设）：只应用预设实际携带的节，
  ///   每节内部同样以基线补齐缺失键（只覆盖自己的所有配置）。
  /// 有意不复写的例外：
  /// - chainOrder（全局路由选择）；
  /// - 会话级参数（`sessionOnly`，全部 routing 设备/ASIO/模式镜像）——整节
  ///   跳过，预设不携带也不复写（2026-10-28：此前该标志无消费方，导致载入
  ///   预设会清空输出设备与 ASIO 缓冲并即时落盘）。
  /// 返回因节内错误被跳过的节数（SES-1，2026-11-30 增量审查）：单节的
  /// 值类型错误只跳过本节，其余节与末尾 chainOrder/命名/指纹照常执行，
  /// 不再留下半应用状态；调用方（会话恢复）据此决定是否回放旧锚点。
  /// 被跳过的节尽力保持不变（APP-26，2026-12-21；RV22-APP-09 降级
  /// 口径）：spec 值与钩子列表元素类型在写模型前预校验拦截；钩子
  /// （postApply）中途抛出时把本节尽力回滚到应用前的镜像。残余不可
  /// 撤销项：钩子的节外副作用、routing 异步管线重建、EQ 回滚经曲线
  /// 重采样的近似还原、钩子写入的 sessionOnly 会话键——这些不在镜像
  /// 保证内，靠预校验把可预见的抛错前移到写入之前。
  static int apply(
    AppModel m,
    AuraPreset preset, {
    bool fullRewrite = true,
    bool respectSystemFx = true,
  }) {
    m.enterPresetApplyScope();
    try {
      return _apply(
        m,
        preset,
        fullRewrite: fullRewrite,
        respectSystemFx: respectSystemFx,
      );
    } finally {
      m.exitPresetApplyScope();
    }
  }

  static int _apply(
    AppModel m,
    AuraPreset preset, {
    bool fullRewrite = true,
    bool respectSystemFx = true,
  }) {
    // 始终在副本上应用：默认合并/节钩子都不得改写调用方持有的
    // AuraPreset.params。
    final src = Map<String, dynamic>.from(preset.params);
    final p = fullRewrite ? _mergeDefaults(src) : src;

    var skippedSections = 0;
    for (final section in ParamRegistry.sections) {
      if (_isSessionOnlySection(section)) continue;
      // system_fx：未映射的效果节不得被预设重新开启（细审 #13）。
      // visualizer/routing 不在效果链内，仍按原口径应用。
      if (respectSystemFx &&
          m.systemFxMode &&
          section.name != 'visualizer' &&
          section.name != 'routing' &&
          !AppModel.systemFxSupportedCards.contains(section.name)) {
        // 该节没有真正应用：必须计入部分应用，不能静默当作完整成功。
        skippedSections++;
        continue;
      }
      // 可视化偏好节（2026-10-31）：只在**用户预设显式携带**时应用。
      // 出厂预设 / 旧版预设的 visualizer 段是生成基线时补进去的出厂值，
      // 让它们覆盖用户已定制的风格/配色/歌词源会导致「载入音效预设 =
      // 视觉风格被重置」，与 theme/locale（只随 config）的口径不一致。
      if (section.name == 'visualizer' &&
          (preset.isFactory || !preset.params.containsKey('visualizer'))) {
        continue;
      }
      // APP-26（2026-12-21）：写模型之前留存本节的回滚镜像。钩子（postApply）
      // 抛出时常规参数已生效、customApplyOnly 节可能已写了一半——只记账不
      // 回滚就成了「记为跳过、实际部分应用」的混合态，与下方注释不符。
      Map<String, dynamic>? rollback;
      try {
        var secData = (p[section.name] as Map<String, dynamic>?) ?? {};
        if (secData.isEmpty) continue;
        if (section.name == 'comp') {
          final frequencies = [
            for (var i = 0; i < 7; i++) secData['freq${i + 1}'],
          ];
          if (frequencies.every((value) => value is num)) {
            final normalized = ParamRegistry.normalizeCompFrequencies(
              frequencies.map((value) => (value as num).toDouble()).toList(),
            );
            secData = Map<String, dynamic>.from(secData);
            for (var i = 0; i < normalized.length; i++) {
              secData['freq${i + 1}'] = normalized[i];
            }
          }
        }

        if (section.customApplyOnly) {
          if (section.postApply != null) {
            // RV22-APP-09：钩子元素预校验先行，坏值在写模型前拦截。
            _validateHookData(section, secData);
            rollback = _sectionMirror(m, section);
            section.postApply!(m, secData, fullRewrite);
          }
          continue;
        }

        // 1. 将 specs 按 order 分组：常规参数 (order < 100) 先设，总开关 (order >= 100) 后开
        final preSpecs = <ParamSpec>[];
        final postSpecs = <ParamSpec>[];
        for (final spec in section.specs) {
          if (!spec.isPresetSerializable) continue;
          if (spec.isSessionOnly) continue;
          if (spec.isDerivation) continue;
          if (spec.order >= 100) {
            postSpecs.add(spec);
          } else {
            preSpecs.add(spec);
          }
        }
        preSpecs.sort((a, b) => a.order.compareTo(b.order));
        postSpecs.sort((a, b) => a.order.compareTo(b.order));

        // 2. 整节校验先行：任一 spec 的值类型不合法就在写模型前抛出，由节级
        //    catch 记账并跳过本节——避免前序 spec.write 已生效却把本节记为
        //    skipped 的混合态（校验包含 preSpecs 与 postSpecs）。
        for (final spec in preSpecs) {
          _validateSpec(spec, secData);
        }
        for (final spec in postSpecs) {
          _validateSpec(spec, secData);
        }
        // RV22-APP-09：钩子自己解析的列表/标量键（eq gains/qs、post
        // channelTrims 等）同样在写模型前预校验，不靠写后回滚兜底。
        _validateHookData(section, secData);

        rollback = _sectionMirror(m, section);

        // 3. 依次应用常规参数
        for (final spec in preSpecs) {
          _applySpec(m, spec, secData);
        }

        // 4. 节级拦截钩子 (如 EQ 曲线重采样、混响预设与自定义参数互斥保护)
        if (section.postApply != null) {
          section.postApply!(m, secData, fullRewrite);
        }

        // 5. 依次应用开关参数 (确保模块在所有系数就绪后再激活，防止切预设时爆音)
        for (final spec in postSpecs) {
          _applySpec(m, spec, secData);
        }
      } catch (e, st) {
        // SES-1：节内类型错误（如 gains 喂字符串数组）在此隔离——
        // 跳过坏节并记账，不中断整个应用。
        swallow(e, st);
        skippedSections++;
        if (rollback != null) {
          _rollbackSection(m, section, rollback, fullRewrite);
        }
      }
    }

    // 路由链顺序 (顶层非标属性)。RV22-APP-09：纳入 try 并计 skipped——
    // 此前在循环外无保护，抛错时节已应用但身份/指纹未更新；类型坏值
    // 也静默忽略、伪装完整应用。
    if (p.containsKey('chainOrder')) {
      try {
        final chainOrder = p['chainOrder'];
        if (chainOrder is! String) {
          throw FormatException(
              'preset chainOrder type mismatch: ${chainOrder.runtimeType}');
        }
        m.setGraphOrder(chainOrder);
      } catch (e, st) {
        swallow(e, st);
        skippedSections++;
      }
    }

    m.normalizeSpatialStyleAfterPresetApply();
    m.activePresetName = preset.name;
    // 活跃身份带阵营（APP2-24 残余）：面板按（名字+阵营）高亮。
    m.activePresetIsFactory = preset.isFactory;
    // 脏跟踪锚点（2026-10-16 决策 #3）：应用成功后把当前状态记为
    // 「不脏」的基准；之后任意参数偏离都会使 fingerprintOf 失配
    // → 进入自定义/未保存态。会话恢复路径（restoreMemoryImage）随后
    // 会用会话里存的锚点覆盖本值，见 session_memory.dart。
    m.appliedPresetFingerprint = fingerprintOf(m);
    // 应用即归零（2026-10-28）：此前要等下一次防抖 evaluatePresetDirty
    // 才清，界面上「自定义（未保存）」徽标会多挂一个防抖窗口。
    // 部分应用（systemFx 未映射效果/坏节）不能伪装成完整干净态。
    m.presetPartiallyApplied = skippedSections > 0;
    m.presetDirty = skippedSections > 0;
    return skippedSections;
  }

  /// 整节都是会话级参数（`sessionOnly`）→ 该节与预设系统完全无关。
  static bool _isSessionOnlySection(ParamSection s) =>
      s.specs.isNotEmpty && s.specs.every((x) => x.isSessionOnly);

  /// 单节回滚镜像（APP-26）：节结构与 [snapshot] 一致（spec 读值 +
  /// customSnapshot）。镜像含 sessionOnly spec 的读值，但
  /// [_rollbackSection] 不回写 sessionOnly spec（应用路径同样跳过，
  /// 故无害）；钩子若写了会话键则不在回滚保证内（RV22-APP-09 残余）。
  /// 镜像只用于回滚，不落盘。
  static Map<String, dynamic> _sectionMirror(AppModel m, ParamSection section) {
    final secMap = <String, dynamic>{};
    for (final spec in section.specs) {
      if (!spec.isPresetSerializable) continue;
      final val = spec.read(m);
      if (spec.subSection != null) {
        final subMap = secMap.putIfAbsent(
            spec.subSection!, () => <String, dynamic>{});
        subMap[spec.key] = val is List ? List.of(val) : val;
      } else {
        secMap[spec.key] = val is List ? List.of(val) : val;
      }
    }
    if (section.customSnapshot != null) {
      section.customSnapshot!(m, secMap);
    }
    return secMap;
  }

  /// 节应用失败后把 [mirror] 写回模型（APP-26）。尽力而为：单个 spec 或钩子
  /// 回写失败只留痕、继续其余回写——回滚失败不改变「本节计入跳过」的结论，
  /// 也不会比不回滚更糟。顺序与应用一致（常规参数 → 钩子 → 总开关），保证
  /// 开关重新打开时系数已恢复。
  static void _rollbackSection(
    AppModel m,
    ParamSection section,
    Map<String, dynamic> mirror,
    bool fullRewrite,
  ) {
    final preSpecs = <ParamSpec>[];
    final postSpecs = <ParamSpec>[];
    for (final spec in section.specs) {
      if (!spec.isPresetSerializable) continue;
      if (spec.isSessionOnly) continue;
      if (spec.isDerivation) continue;
      if (spec.order >= 100) {
        postSpecs.add(spec);
      } else {
        preSpecs.add(spec);
      }
    }
    preSpecs.sort((a, b) => a.order.compareTo(b.order));
    postSpecs.sort((a, b) => a.order.compareTo(b.order));
    for (final spec in preSpecs) {
      try {
        _applySpec(m, spec, mirror);
      } catch (e, st) {
        swallow(e, st);
      }
    }
    if (section.postApply != null) {
      try {
        section.postApply!(m, mirror, fullRewrite);
      } catch (e, st) {
        swallow(e, st);
      }
    }
    for (final spec in postSpecs) {
      try {
        _applySpec(m, spec, mirror);
      } catch (e, st) {
        swallow(e, st);
      }
    }
  }

  static dynamic _readSpecValue(
      ParamSpec spec, Map<String, dynamic> secData) {
    dynamic raw;
    if (spec.subSection != null) {
      final sub = secData[spec.subSection!] as Map<String, dynamic>?;
      raw = sub == null ? null : _readSectionValue(sub, spec.key);
    } else {
      raw = _readSectionValue(secData, spec.key);
    }
    return raw;
  }

  /// 钩子（postApply）自解析键的预校验（RV22-APP-09）：钩子用
  /// `(e as num)` / `as bool` 强转的元素与标量，坏值此前要写到一半
  /// 才抛、靠回滚兜底；这里在写模型前整节拦截。只校验钩子实际消费
  /// 的键与形态，未知键仍按既有口径忽略。
  static void _validateHookData(
      ParamSection section, Map<String, dynamic> secData) {
    void numList(String key) {
      final raw = secData[key];
      if (raw == null) return;
      if (raw is! List ||
          raw.any((e) => e is! num || !e.toDouble().isFinite)) {
        throw FormatException(
            'preset hook value type mismatch: ${section.name}.$key');
      }
    }

    void numValue(String key) {
      final raw = secData[key];
      if (raw == null) return;
      if (raw is! num || !raw.toDouble().isFinite) {
        throw FormatException(
            'preset hook value type mismatch: ${section.name}.$key');
      }
    }

    void boolValue(String key) {
      final raw = secData[key];
      if (raw != null && raw is! bool) {
        throw FormatException(
            'preset hook value type mismatch: ${section.name}.$key');
      }
    }

    void stringValue(String key) {
      final raw = secData[key];
      if (raw != null && raw is! String) {
        throw FormatException(
            'preset hook value type mismatch: ${section.name}.$key');
      }
    }

    switch (section.name) {
      case 'eq':
        numList('frequencies');
        numList('gains');
        numList('qs');
      case 'stereo':
        numList('bands');
        boolValue('on');
        boolValue('bandUsed');
        numValue('mix');
      case 'post':
        numList('channelTrims');
      case 'liveprog':
      case 'liveprogmc':
        numList('params');
        boolValue('enabled');
        stringValue('codeHash');
      case 'reverb':
        numValue('preset');
        boolValue('enable');
        for (final key in const [
          'decay',
          'damp',
          'wet',
          'dry',
          'roomSize',
          'stereoWidth',
        ]) {
          numValue(key);
        }
      case 'routing':
        boolValue('pipelineInputEnabled');
        boolValue('pipelineOutputEnabled');
        boolValue('monitorMirroring');
        stringValue('pipelineInputDevice');
        stringValue('pipelineOutputDevice');
        stringValue('vaioOutputEndpoint');
        stringValue('apoTargetEndpoint');
        stringValue('asioDriver');
        numValue('asioBufSize');
        numValue('asioOutPair');
    }
  }

  /// 只校验、不写模型；类型不合法时抛出的异常由节级 catch 记账并跳过本节。
  static void _validateSpec(ParamSpec spec, Map<String, dynamic> secData) {
    final raw = _readSpecValue(spec, secData);
    if (raw != null && !_isAcceptableValue(spec, raw)) {
      throw FormatException(
          'preset value type mismatch: ${spec.id} (${raw.runtimeType})');
    }
  }

  static void _applySpec(
      AppModel m, ParamSpec spec, Map<String, dynamic> secData) {
    final raw = _readSpecValue(spec, secData);
    if (raw != null) {
      if (!_isAcceptableValue(spec, raw)) {
        // ParamSpec.cast 对坏类型会静默回落默认值；在预设应用路径上
        // 这等于悄悄改写用户数据。抛出由节级 catch 记账并跳过本节。
        throw FormatException(
            'preset value type mismatch: ${spec.id} (${raw.runtimeType})');
      }
      spec.write(m, spec.cast(raw));
    }
  }

  /// 读取节内值；兼容两种等价 JSON 写法：
  /// 扁平点号键（`{"band1.attack": 0.2}`）与自然嵌套（`{"band1": {...}}`）。
  /// 旧实现只认扁平键，嵌套写法会被静默忽略而门禁 `_flatten` 看不出来。
  static dynamic _readSectionValue(Map<String, dynamic> secData, String key) {
    final direct = secData[key];
    if (direct != null) return direct;
    if (!key.contains('.')) return null;
    dynamic cur = secData;
    for (final part in key.split('.')) {
      if (cur is! Map) return null;
      cur = cur[part];
      if (cur == null) return null;
    }
    return cur;
  }

  /// 预设值的可接受类型；与 [ParamSpec.cast] 的宽松转换不同，这里用于
  /// 在应用前显式拒收「cast 会静默回落默认值」的坏值。
  static bool _isAcceptableValue(ParamSpec spec, Object raw) {
    switch (spec.type) {
      case ParamType.float:
        if (raw is num) return raw.toDouble().isFinite;
        if (raw is String) {
          final v = double.tryParse(raw);
          return v != null && v.isFinite;
        }
        return false;
      case ParamType.int32:
        if (raw is num) return raw.toDouble().isFinite;
        return raw is String && int.tryParse(raw) != null;
      case ParamType.boolean:
        if (raw is bool || raw is num) return true;
        if (raw is String) {
          final s = raw.trim().toLowerCase();
          return s == 'true' || s == 'false' || s == '1' || s == '0';
        }
        return false;
      case ParamType.string:
        return raw is String;
      case ParamType.blob:
        return raw is List &&
            raw.every((e) => e is num && e.toDouble().isFinite);
    }
  }

  /* ---- 脏跟踪指纹（2026-10-16 决策 #3）---- */

  /// 模型当前参数状态的规范化指纹：snapshot params 的 JSON 编码。
  /// snapshot 构建顺序确定 → 同一状态两次编码逐字节一致；
  /// 与 [AppModel.appliedPresetFingerprint] 失配即「偏离预设」。
  /// 开销：一次完整 snapshot（22 节），仅在 apply 与防抖保存回调中调用，
  /// 不在 setter 热路径上（用户快速频繁改动时只花防抖间隔一次的开销）。
  /// 指纹参数快照：visualizer 是视觉偏好，出厂预设明确不覆盖它，
  /// 若纳入指纹会让「改配色」误把音效预设标脏（2026-12-18 审查）。
  static Map<String, dynamic> _fingerprintParams(AppModel m) {
    final params = snapshot(m, name: '__fingerprint__').params;
    params.remove('visualizer');
    return params;
  }

  static String fingerprintOf(AppModel m) => jsonEncode(_fingerprintParams(m));

  /// 预设键集哈希：只随「参数键集」变化，不随值变化。会话保存/恢复用它
  /// 判断旧锚点是否仍可采纳，避免新增参数后靠手工升 schema 版本。
  static String fingerprintKeyHash(Map<String, dynamic> params) {
    final keys = <String>[];
    void walk(Map<dynamic, dynamic> m, String prefix) {
      for (final e in m.entries) {
        final path = prefix.isEmpty ? '${e.key}' : '$prefix.${e.key}';
        if (e.value is Map) {
          walk(e.value as Map, path);
        } else {
          keys.add(path);
        }
      }
    }
    walk(params, '');
    keys.sort();
    return _fnv1a(keys.join('\n'));
  }

  static String fingerprintSchemaHashOf(AppModel m) =>
      fingerprintKeyHash(_fingerprintParams(m));

  /// 恢复默认用的「出厂基线预设」：优先使用 assets/defaults.json；
  /// 未预载时退回一个全默认模型快照，保证复位不是空操作。
  static AuraPreset defaultPreset() {
    final base = _defaultsParams();
    final params = base.isNotEmpty
        ? Map<String, dynamic>.from(base)
        : snapshot(AppModel(testing: true), name: '__factory_defaults__').params;
    return AuraPreset(
      schemaVersion: schemaVersionCurrent,
      name: '__factory_defaults__',
      createdAt: DateTime.now().toIso8601String(),
      params: params,
    );
  }

  /* ---- 出厂预设内容外置 + 默认基线（2026-10-16）----
   * _builtInPresets 已删除：预设内容全部移至 assets/presets/（JSON 资产）。
   * 出厂 JSON 经 ensureInitialized 版本化落盘，listAll 从磁盘读回。
   * 默认基线（apply 全量复写的数据源）：assets/presets/defaults.json。
   * 生成/再生成方式：test/zz_gen_factory_presets.dart（一次性工具）。 */

  /// 全量复写合并：基线为底、预设键优先（深合并，逐键）。
  /// 基线不可得（资产未预载）时原样返回，退化为旧语义。
  static Map<String, dynamic> _mergeDefaults(Map<String, dynamic> src) {
    final base = _defaultsParams();
    if (base.isEmpty) return src;
    return _deepMergeMaps(base, src);
  }

  static Map<String, dynamic> _defaultsParams() {
    final raw = _defaultsJson;
    if (raw == null || raw.isEmpty) {
      // 降级留痕（2026-10-28）：资产未预载/缺失时 _mergeDefaults 会原样返回，
      // 语义从「全部复写」悄悄退回「缺节不碰」。此前无任何留痕，排障只能靠猜。
      if (!_defaultsMissingReported) {
        _defaultsMissingReported = true;
        dbgLog('[PresetLibrary] defaults.json 未预载：fullRewrite 退化为合并且不复位缺失键');
      }
      return {};
    }
    try {
      final obj = jsonDecode(raw) as Map<String, dynamic>;
      final params = obj['params'];
      if (params is Map<String, dynamic>) return params;
      if (params is Map) return Map<String, dynamic>.from(params);
    } catch (e, st) { swallow(e, st); }
    return {};
  }

  static bool _defaultsMissingReported = false;

  static Map<String, dynamic> _deepMergeMaps(
      Map<String, dynamic> base, Map<String, dynamic> over) {
    final out = Map<String, dynamic>.of(base);
    over.forEach((k, v) {
      final b = out[k];
      if (v is Map && b is Map) {
        out[k] = _deepMergeMaps(
            Map<String, dynamic>.from(b), Map<String, dynamic>.from(v));
      } else {
        out[k] = v;
      }
    });
    return out;
  }
}
