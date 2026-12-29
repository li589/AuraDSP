/*
 * session_memory.dart — AuraDSP 持久化会话记忆引擎
 *
 * 职责：在用户调音与参数变动时，防抖自动保存全局状态快照到
 * ConfigManager.dataDir/session_state.json（S5b 起用户数据根）。
 * 启动时自动读取并无缝重放下发，实现“退出即保存，打开即恢复”。
 */

import 'dart:io';

import 'config.dart';
import 'audio_modes.dart';
import '../platform/platform_profile.dart';
import 'io/document_store.dart';
import 'plugins/plugin_manager.dart';
import 'presets.dart';
import 'state.dart';
import 'visualizer_types.dart';

import 'error_sink.dart';

/// Parse only finite, non-negative integral versions; null means malformed.
int? _parseIntegralVersion(Object? value) {
  if (value is! num ||
      !value.isFinite ||
      value < 0 ||
      value != value.truncateToDouble()) {
    return null;
  }
  return value.toInt();
}

/// 会话插件槽位逐条容错解析（APP1-44，纯函数）：单字段类型
/// 畸形只回落该字段/跳过该条，绝不中断其后全部参数恢复；
/// slot/stage/channels/routeChannels 钳制到合法域，越界值
/// 不下发引擎。
List<SavedPluginSlot> parseSavedPluginSlots(Object? raw) {
  final out = <SavedPluginSlot>[];
  if (raw is! List) return out;
  int intOr(Object? v, int def) =>
      v is num && v.isFinite ? v.toInt() : def;
  for (final item in raw) {
    if (item is! Map) continue;
    final path = item['path'];
    if (path is! String || path.isEmpty) continue;
    final routeRaw = item['routeChannels'];
    out.add(SavedPluginSlot(
      slot: intOr(item['slot'], 0).clamp(0, PluginManager.kMaxSlots - 1),
      path: path,
      id: item['id'] is String ? item['id'] as String : '',
      bypass: item['bypassed'] is bool ? item['bypassed'] as bool : false,
      stage: intOr(item['stage'], PluginInsertStage.defaultStage)
          .clamp(0, PluginInsertStage.values.length - 1),
      channels: intOr(item['channels'], 0xFF).clamp(0, 0xFF),
      routeChannels: routeRaw is List
          ? routeRaw.map((e) => intOr(e, 0xFF).clamp(0, 0xFF)).toList()
          : null,
    ));
  }
  return out;
}

abstract final class SessionMemory {
  /// 会话快照 schema（2026-12-18：预设键集/回放/清除语义调整后的唯一版本）。
  /// 不做旧版本迁移；`load()` 对任何非本版本文件先隔离留证再放弃。
  static const int schemaVersion = 10;

  static String get sessionPath =>
      '${ConfigManager.dataDir}${Platform.pathSeparator}session_state.json';

  /// 保存会话快照
  static bool save(AppModel m) {
    try {
      final snapshot = PresetLibrary.snapshot(m, name: '__session_memory__');
      final slotSnapshots = <Map<String, dynamic>>[];
      for (var s = 0; s < PluginManager.kMaxSlots; s++) {
        final p = m.pluginManager.getSlotPlugin(s);
        slotSnapshots.add({
          'slot': s,
          'path': p?.path,
          'id': p?.id,
          'bypassed': m.pluginManager.isSlotBypassed(s),
          'stage': m.pluginManager.getSlotStage(s),
          'channels': m.pluginManager.getSlotChannels(s),
          // F-6：VB 各路 Ch 记忆（非 VB 下恒 0xFF，无害）。
          'routeChannels': [
            for (var g = 0; g < 8; g++)
              m.pluginManager.getSlotChannels(s, group: g),
          ],
        });
      }

      // 脏跟踪（决策 #3）：保存前统一重算一次（防抖后的低频路径），
      // 顺带把「自定义（未保存）」徽标刷给 UI。
      m.evaluatePresetDirty();

      final payload = {
        // v10（2026-12-18）：预设键集变化改用 fingerprintSchema 判断，
        // 不再靠版本号猜锚点；旧版本会话一律隔离、不回放。
        'version': schemaVersion,
        'fingerprintSchema': PresetLibrary.fingerprintSchemaHashOf(m),
        'activePresetName': m.activePresetName,
        'activePresetIsFactory': m.activePresetIsFactory,
        'appliedPresetFingerprint': m.appliedPresetFingerprint,
        'presetDirty': m.presetDirty,
        'presetPartial': m.presetPartiallyApplied,
        'channelsMode': m.channelsMode,
        'channelsUpmixFill': m.channelsUpmixFill,
      'channelsCountMode': m.channelsCountMode,
      'channelsCount': m.channelsCount,
      'channelsLayout': m.channelsLayout,
        'audioMode': m.audioMode,
        'modeCategory': m.modeCategory,
        'attachmentMode': m.attachmentMode,
        'pipelineInput': m.pipelineInput,
        'pipelineOutput': m.pipelineOutput,
        'asioFlavor': m.config.asioFlavor,
        'asioRenderEndpoint': m.config.asioRenderEndpoint,
        'pipelineInputDevice': m.pipelineInputDevice,
        'pipelineOutputDevice': m.pipelineOutputDevice,
        'pipelineInputEnabled': m.pipelineInputEnabled,
        'pipelineOutputEnabled': m.pipelineOutputEnabled,
        'asioDriver': m.config.asioDriver,
        'asioBufSize': m.config.asioBufSize,
        'asioOutPair': m.config.asioOutPair,
        'vaioOutputEndpoint': m.config.vaioOutputEndpoint,
        'apoTargetEndpoint': m.config.apoTargetEndpoint,
        'monitorMirroring': m.monitorMirroring,
        'source51Mode': m.source51Mode,
        'convIrPath': m.convIrPath,
        'ddcPath': m.ddcPath,
        'lpCode': m.lpCode,
        'lpDraftCode': m.lpDraftCode,
        'lpMcCode': m.lpMcCode,
        'lpMcDraftCode': m.lpMcDraftCode,
        'lpSliderValues': m.lpSliderValues.map((k, v) => MapEntry(k.toString(), v)),
        // APP1-43：MC slider9..64 与自定义变量随会话保存
        'lpMcSliderValues':
            m.lpMcSliderValues.map((k, v) => MapEntry(k.toString(), v)),
        'arbmagString': m.arbmagString,
        'pluginPath': m.pluginManager.getSlotPlugin(0)?.path,
        'pluginId': m.pluginManager.getSlotPlugin(0)?.id,
        'pluginBypass': m.pluginManager.isSlotBypassed(0),
        'pluginPdc': m.pluginManager.pdcEnabled,
        'slots': slotSnapshots,
        // 可视化配置（2026-10-31）：此前只存在页面私有状态，重启即丢。
        // 与 config.json 同源；会话快照优先（用户改完立刻退出也能恢复）。
        // 全局 + 每方案覆盖表分开存（2026-11-23）：旧实现存生效
        // 值，恢复时生效值变全局会与覆盖表叠加；分开存可精确重建。
        'visualizer': m.config.visualizerConfig.toJson(),
        'visualizerPerStyle': m.config.visualizerPerStyle
            .map((k, v) => MapEntry(k, v.toJson())),
        'parameters': snapshot.params,
      };

      return ConfigManager.writeJsonFile(sessionPath, payload);
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 最近一次 [load] 是否把原件留在了原地：文件读不出 / 非当前 schema，且隔离
  /// （改名留证）失败。为 true 时调用方**不得**在启动时保存默认态——那会直接把
  /// 原件（可能是未来版本写的数据）覆盖掉（APP-27，2026-12-20）。
  static bool originalLeftInPlace = false;

  /// 测试注入：隔离改名替身（默认真实 renameSync）。参数 (源, 目标)。
  static void Function(String from, String to)? quarantineRenameForTesting;

  /// 读取会话快照
  static Map<String, dynamic>? load() {
    originalLeftInPlace = false;
    final read = DocumentStore.readJson(sessionPath);
    if (!read.ok) {
      // SES-2：语法损坏的会话文件先隔离留证——否则启动随后的
      // 无条件 save 会以默认态无备份覆盖（文件不存在时为空操作）。
      return _abandonOriginal();
    }
    final data = read.data!;
    // 2026-12-18：不再做旧版本兼容/部分回放。非当前 schema（未来版本、
    // 畸形版本、缺失版本）先隔离留证，再当不存在处理；启动随后的默认
    // 快照不会覆盖原件。
    final version = _parseIntegralVersion(data['version']);
    if (version != schemaVersion) {
      return _abandonOriginal();
    }
    return data;
  }

  /// 隔离原件并放弃读取。隔离失败且原件仍在时置 [originalLeftInPlace]。
  static Map<String, dynamic>? _abandonOriginal() {
    if (!_quarantineSessionFile() && File(sessionPath).existsSync()) {
      originalLeftInPlace = true;
    }
    return null;
  }

  /// 把当前 session_state.json 改名隔离为 `.corrupt-<毫秒戳>` 留证
  /// （与预设 _quarantineCorruptUserPreset / config 的 APP-01 口径
  /// 一致）。
  ///
  /// 返回 true = 原件已不在原位（改名成功，或本来就没有文件）；
  /// false = 改名失败（原件仍在，调用方不得覆盖）。失败只记账，不阻塞启动。
  static bool _quarantineSessionFile() {
    try {
      final file = File(sessionPath);
      if (file.existsSync()) {
        final to = '$sessionPath.corrupt-'
            '${DateTime.now().millisecondsSinceEpoch}';
        final rename = quarantineRenameForTesting;
        if (rename != null) {
          rename(sessionPath, to);
        } else {
          file.renameSync(to);
        }
      }
      return true;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 恢复内存镜像（UI 启动初期，引擎未连接前）。
  ///
  /// 返回 false 表示快照不适用/结构不可恢复；此时调用方必须跳过
  /// 「恢复后立即 save」的对齐写盘，避免用半恢复状态覆盖原件。
  static bool restoreMemoryImage(AppModel m, Map<String, dynamic> session) {
    if (_parseIntegralVersion(session['version']) != schemaVersion) {
      return false;
    }
    try {
      // RV22-APP-18：名字缺失/为空时阵营与 partial 不采纳——半残
      // 身份（无名 + bool 阵营）继续持久化只会让高亮/删除判读错位。
      final storedName = session['activePresetName'];
      final hasPresetName = storedName is String && storedName.isNotEmpty;
      m.activePresetName = hasPresetName ? storedName : null;
      // 阵营（APP2-24 残余）：旧会话没有这个字段 → 保持未知，面板退回只按
      // 名字高亮。
      final storedFactory = session['activePresetIsFactory'];
      m.activePresetIsFactory =
          hasPresetName && storedFactory is bool ? storedFactory : null;
      final storedPartial = hasPresetName &&
          session['presetPartial'] is bool &&
          session['presetPartial'] as bool;
      if (session['channelsMode'] is num) {
        // clamp 同 state_core 镜像路径：历史 UI 的非法 2（"7.1"）不得复苏
        m.channelsMode = (session['channelsMode'] as num).toInt().clamp(0, 1);
      }
      if (session['channelsUpmixFill'] is num) {
        m.channelsUpmixFill = (session['channelsUpmixFill'] as num).toInt().clamp(0, 1);
      }
      if (session['channelsCountMode'] is num) {
        m.channelsCountMode = (session['channelsCountMode'] as num).toInt().clamp(0, 1);
      }
      if (session['channelsCount'] is num) {
        final c = (session['channelsCount'] as num).toInt();
        m.channelsCount = (c == 2 || c == 4 || c == 6 || c == 8) ? c : 2;
      }
      // 5.1.2 已移除：旧会话里的 layout=1 一律回退 legacy 7.1（字段保留
      // 仅为会话/配置兼容，取值恒为 0）。
      m.channelsLayout = 0;
      if (session['audioMode'] is String) {
        m.audioMode = AudioModes.normalize(session['audioMode'] as String);
        m.config.audioMode = m.audioMode;
        m.config.modeCategory = AudioModes.categoryForMode(m.audioMode);
        if (m.config.modeCategory == AudioModes.categoryAttachment) {
          m.config.attachmentMode = (m.audioMode == 'vbcallback')
              ? AudioModes.attachVoicemeeterApi
              : AudioModes.attachSysApo;
        } else if (!PlatformProfile.isLinux) {
          // Windows 管线口径（细审 R-D L8）：Linux 模式集
          // （system/virtual/driver）走 else 会把
          // pipelineOutput 写成 'wasapi' 惰性落盘，不写。
          if (m.audioMode == 'asio') {
            m.config.pipelineOutput = AudioModes.outputAsioClient;
          } else if (m.audioMode == 'vaio') {
            if (m.config.pipelineOutput == AudioModes.outputAsioClient) {
              m.config.pipelineOutput = AudioModes.outputVaio;
            }
          } else {
            m.config.pipelineOutput = AudioModes.outputWasapi;
          }
        }
      }
      if (session['modeCategory'] is String) {
        m.config.modeCategory = session['modeCategory'] as String;
      }
      if (session['attachmentMode'] is String) {
        m.config.attachmentMode = session['attachmentMode'] as String;
      }
      if (session['pipelineInput'] is String) {
        m.config.pipelineInput = session['pipelineInput'] as String;
      }
      if (session['pipelineOutput'] is String) {
        m.config.pipelineOutput = session['pipelineOutput'] as String;
      }
      if (session['pipelineInputDevice'] is String) {
        m.config.pipelineInputDevice = session['pipelineInputDevice'] as String;
      }
      if (session['pipelineOutputDevice'] is String) {
        m.config.pipelineOutputDevice = session['pipelineOutputDevice'] as String;
      }
      if (session['pipelineInputEnabled'] is bool) {
        m.config.pipelineInputEnabled = session['pipelineInputEnabled'] as bool;
      }
      if (session['pipelineOutputEnabled'] is bool) {
        m.config.pipelineOutputEnabled = session['pipelineOutputEnabled'] as bool;
      }
      if (session['asioFlavor'] is String) {
        m.config.asioFlavor = session['asioFlavor'] as String;
      }
      if (session['asioRenderEndpoint'] is String) {
        m.config.asioRenderEndpoint = session['asioRenderEndpoint'] as String;
      }
      // ASIO 模式重构 S1：旧会话（管线类别 + ASIO 管线对）恢复后
      // 统一提升为 ASIO 范式，与 config 加载同口径（migrateParadigm）。
      // 会话本身没存 flavor 时传 null 按会话的管线对推导，不被
      // config 的缺省 client 短路（同 config 构造的口径注）。
      final mig = AudioModes.migrateParadigm(
        category: m.config.modeCategory,
        pipelineInput: m.config.pipelineInput,
        pipelineOutput: m.config.pipelineOutput,
        asioFlavor:
            session['asioFlavor'] is String ? m.config.asioFlavor : null,
      );
      m.config.modeCategory = mig.category;
      m.config.asioFlavor = mig.flavor;
      // 模式一致性收口（2026-12-29 owner 第一批反馈）：旧会话可能
      // 存着 audioMode='sysapo' + modeCategory='pipeline' 的混合态
      // （旧默认归一化产物）；恢复后与 config 加载同口径以类别为准
      // 重算，避免会话把修复后的配置又拉回 APO 影子。
      final modeFix = AudioModes.reconcileMode(
        audioMode: m.config.audioMode,
        modeCategory: m.config.modeCategory,
        attachmentMode: m.config.attachmentMode,
        pipelineInput: m.config.pipelineInput,
        pipelineOutput: m.config.pipelineOutput,
        asioFlavor: m.config.asioFlavor,
      );
      m.audioMode = modeFix.audioMode;
      m.config.audioMode = modeFix.audioMode;
      m.config.modeCategory = modeFix.modeCategory;
      m.config.asioFlavor = modeFix.asioFlavor;
      m.pluginManager.setVbMultiBus(m.audioMode == 'vbcallback');
      m.pluginManager.setApoShadow(
        AudioModes.capsFor(m.audioMode).pluginProcessing ==
            PluginProcessing.apo,
      );
      if (session['asioDriver'] is String) {
        m.config.asioDriver = session['asioDriver'] as String;
      }
      if (session['asioBufSize'] is num) {
        m.config.asioBufSize = (session['asioBufSize'] as num).toInt();
      }
      if (session['asioOutPair'] is num) {
        m.config.asioOutPair = (session['asioOutPair'] as num).toInt();
      }
      if (session['vaioOutputEndpoint'] is String) {
        m.config.vaioOutputEndpoint = session['vaioOutputEndpoint'] as String;
      }
      if (session['apoTargetEndpoint'] is String) {
        m.config.apoTargetEndpoint = session['apoTargetEndpoint'] as String;
      }
      if (session['monitorMirroring'] is bool) {
        m.config.monitorMirroring = session['monitorMirroring'] as bool;
      }
      if (session['source51Mode'] is num) {
        m.source51Mode = (session['source51Mode'] as num).toInt().clamp(0, 1);
      }
      if (session['convIrPath'] is String) {
        m.convIrPath = session['convIrPath'] as String;
      }
      if (session['ddcPath'] is String) {
        m.ddcPath = session['ddcPath'] as String;
        m.parseVdcMetadata(m.ddcPath!);
      }
      if (session['lpCode'] is String) {
        m.lpCode = session['lpCode'] as String;
      }
      if (session['lpDraftCode'] is String) {
        m.lpDraftCode = session['lpDraftCode'] as String;
      }
      if (session['lpMcCode'] is String) {
        m.lpMcCode = session['lpMcCode'] as String;
      }
      if (session['lpMcDraftCode'] is String) {
        m.lpMcDraftCode = session['lpMcDraftCode'] as String;
      }
      if (session['lpSliderValues'] is Map) {
        m.lpSliderValues.clear();
        (session['lpSliderValues'] as Map).forEach((k, v) {
          final idx = int.tryParse(k.toString());
          if (idx != null && v is num) {
            m.lpSliderValues[idx] = v.toDouble();
            if (idx >= 1 && idx <= 8) {
              m.lpParams[idx - 1] = v.toDouble();
            }
          }
        });
      }
      if (session['lpMcSliderValues'] is Map) {
        m.lpMcSliderValues.clear();
        (session['lpMcSliderValues'] as Map).forEach((k, v) {
          final idx = int.tryParse(k.toString());
          if (idx != null && v is num && v.isFinite) {
            m.lpMcSliderValues[idx] = v.toDouble();
            if (idx >= 1 && idx <= 8) {
              m.lpMcParams[idx - 1] = v.toDouble();
            }
          }
        });
      }
      if (session['arbmagString'] is String) {
        m.arbmagString = session['arbmagString'] as String;
      }

      // 可视化配置（2026-10-31）：会话快照优先于 config.json，
      // 兼容旧会话（无该键 → 保持 config 已加载的值）。
      if (session['visualizerPerStyle'] is Map) {
        final perStyle = <String, VisualizerStyleOverride>{};
        for (final e
            in (session['visualizerPerStyle'] as Map).entries) {
          if (e.key is String && e.value is Map) {
            perStyle[e.key as String] = VisualizerStyleOverride.fromJson(
                Map<String, dynamic>.from(e.value as Map));
          }
        }
        m.config.visualizerPerStyle = perStyle;
      }
      if (session['visualizer'] is Map) {
        final loadedViz = VisualizerConfig.fromJson(
          Map<String, dynamic>.from(session['visualizer'] as Map),
        );
        final sanitizedViz = m.sanitizeLoadedVisualizerConfig(loadedViz);
        m.setVisualizerConfig(
          sanitizedViz,
          // 旧会话里的任意 MilkDrop 路径被清空时，连同 config.json
          // 一起覆盖为清洗后的最新值（不考虑旧用户兼容）。
          persistConfig: false,
          sanitizeMilkdropPath: true,
        );
        if (sanitizedViz != loadedViz) {
          ConfigManager.save(m.config);
        }
      }

      // 多插槽恢复（APP1-44 逐条容错）
      m.savedPluginSlots
        ..clear()
        ..addAll(parseSavedPluginSlots(session['slots']));
      if (m.savedPluginSlots.isEmpty && session['pluginPath'] is String) {
        m.savedPluginPath = session['pluginPath'] as String;
        m.savedPluginId =
            session['pluginId'] is String ? session['pluginId'] as String : '';
        m.savedPluginBypass = session['pluginBypass'] is bool
            ? session['pluginBypass'] as bool
            : false;
        m.savedPluginSlots.add(SavedPluginSlot(
          slot: 0,
          path: m.savedPluginPath!,
          id: m.savedPluginId,
          bypass: m.savedPluginBypass,
          stage: PluginInsertStage.defaultStage,
        ));
      }
      if (session['pluginPdc'] is bool) {
        m.savedPluginPdc = session['pluginPdc'] as bool;
      }

      final params = <String, dynamic>{};
      var parametersMalformed = false;
      if (session.containsKey('parameters')) {
        final rawParameters = session['parameters'];
        if (rawParameters is Map) {
          for (final entry in rawParameters.entries) {
            final key = entry.key;
            final value = entry.value;
            if (key == 'chainOrder') {
              // chainOrder 是标量字符串，不能按通用 Map 节处理。
              if (value is String) {
                params[key] = value;
              } else {
                parametersMalformed = true;
              }
            } else if (key is String && value is Map) {
              params[key] = Map<String, dynamic>.from(value);
            } else {
              // 非 map 的节会在 apply 的类型转换处中断整个恢复；丢弃坏节，
              // 保留其它有效节，并据此放弃旧锚点。
              parametersMalformed = true;
            }
          }
        } else {
          parametersMalformed = true;
        }
      }
      var applyIncomplete = false;
      if (params.isNotEmpty) {
        // PresetLibrary.apply() 末尾会执行 `m.activePresetName = preset.name`。
        // 会话恢复不是「加载某个预设」，所以这里在 apply 之后把名字还原成
        // 会话里存的那个（上面已从 session['activePresetName'] 恢复）。
        // 否则每次启动 activePresetName 都会被覆盖成 '__restored__'，
        // 效果页的预设高亮（比较 m.activePresetName == item.name）永远不命中。
        final restoredPresetName = m.activePresetName;
        // 阵营同理：apply 会把身份改成 __restored__ 的（用户）阵营。
        final restoredPresetFactory = m.activePresetIsFactory;
        final dummyPreset = AuraPreset(
          schemaVersion: PresetLibrary.schemaVersionCurrent,
          name: '__restored__',
          createdAt: DateTime.now().toIso8601String(),
          params: params,
        );
        // 静默回填 model 内存字段。SES-1：节内类型错误被 apply 逐节
        // 隔离跳过时，本次恢复与存档状态并不等价——记账，下方锚点
        // 回放据此否决（与结构损坏同口径，按当前状态重锚）。
        applyIncomplete = PresetLibrary.apply(m, dummyPreset) > 0;
        m.activePresetName = restoredPresetName;
        m.activePresetIsFactory = restoredPresetFactory;
      }

      // 只有参数结构完整且「预设指纹键集」与当前注册表一致时，才回放
      // 会话保存的锚点/脏标记。键集加入/删除（如新增效果参数）会自动
      // 重锚，不再依赖手工升版本号。
      final fingerprintSchema = session['fingerprintSchema'];
      // 手工会话/测试夹具可能不带这个键；生产 save() 恒带。缺失时按
      // 「版本已匹配」接受锚点；带键时必须与当前参数键集一致。
      final schemaMatches = fingerprintSchema is! String ||
          fingerprintSchema == PresetLibrary.fingerprintSchemaHashOf(m);
      if (!parametersMalformed && !applyIncomplete && schemaMatches) {
        if (session['appliedPresetFingerprint'] is String) {
          m.appliedPresetFingerprint =
              session['appliedPresetFingerprint'] as String;
        }
        final storedDirty = session['presetDirty'] is bool
            ? session['presetDirty'] as bool
            : false;
        m.presetDirty = storedDirty || storedPartial;
        m.presetPartiallyApplied = storedPartial;
      } else {
        m.appliedPresetFingerprint = PresetLibrary.fingerprintOf(m);
        m.presetPartiallyApplied = applyIncomplete || parametersMalformed ||
            storedPartial;
        m.presetDirty = m.presetPartiallyApplied;
      }
      return true;
    } catch (e, st) {
      // 恢复中途异常：隔离原件，调用方据此跳过紧接着的对齐保存。
      swallow(e, st);
      _quarantineSessionFile();
      return false;
    }
  }

  /// 清除会话记忆
  static bool clear() {
    try {
      final file = File(sessionPath);
      if (file.existsSync()) file.deleteSync();
      return true;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }
}
