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
import 'param_schema.dart';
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
        // v5：+ appliedPresetFingerprint / presetDirty —— 未保存的自定义态
        // 随会话记忆，重启后仍显示「自定义（未保存）」（决策 #3）。
        // v7（2026-10-28）：指纹不再包含 routing（sessionOnly 移出预设系统）
        // → 恢复端按版本丢弃 v6 及更早的锚点，见 restoreMemoryImage。
        // v8（全面复审 S3 / ASIO-1）：asioOutPair 语义统一为起始声道
        // 偏移 → 恢复端对 v7 及更早的存量值做一次性换算。
        // v9（动态压缩器重构 Task 5）：comp 使用真实 threshold/ratio 与
        // 七段频率/增益；v8 及更早会话不得回放旧 comp 参数组或旧指纹。
        'version': 9,
        'savedAt': DateTime.now().toIso8601String(),
        'activePresetName': m.activePresetName,
        'appliedPresetFingerprint': m.appliedPresetFingerprint,
        'presetDirty': m.presetDirty,
        'locale': m.locale.languageCode,
        'themeId': m.themeId.name,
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

  /// 读取会话快照
  static Map<String, dynamic>? load() {
    final read = DocumentStore.readJson(sessionPath);
    if (!read.ok) {
      // SES-2：语法损坏的会话文件先隔离留证——否则启动随后的
      // 无条件 save 会以默认态无备份覆盖（文件不存在时为空操作）。
      _quarantineSessionFile();
      return null;
    }
    final data = read.data!;
    if (_hasUnsupportedVersion(data)) {
      // SES-2：版本字段畸形（字符串等不可解析）或未来版本（> 9，
      // 与 save() 写出的当前版本对应）的 parameters 按设计不回放，
      // 但原文件可能是新版本写下的完整状态——先隔离留证再返回，
      // 启动保存默认态时不丢原件。缺失/null 版本走旧版兼容回放
      // 口径（既有测试钉死），不在此列。
      _quarantineSessionFile();
    }
    return data;
  }

  static bool _hasUnsupportedVersion(Map<String, dynamic> session) {
    final raw = session['version'];
    if (raw == null) return false;
    final v = _parseIntegralVersion(raw);
    return v == null || v > 9;
  }

  /// 把当前 session_state.json 改名隔离为 `.corrupt-<毫秒戳>` 留证
  /// （与预设 _quarantineCorruptUserPreset / config 的 APP-01 口径
  /// 一致）。失败只记账，不阻塞启动。
  static void _quarantineSessionFile() {
    try {
      final file = File(sessionPath);
      if (file.existsSync()) {
        file.renameSync('$sessionPath.corrupt-'
            '${DateTime.now().millisecondsSinceEpoch}');
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 恢复内存镜像（UI 启动初期，引擎未连接前）
  static void restoreMemoryImage(AppModel m, Map<String, dynamic> session) {
    try {
      final rawVersion = session['version'];
      final sessionVersion = session.containsKey('version')
          ? _parseIntegralVersion(rawVersion)
          : 0;
      if (session['activePresetName'] is String) {
        m.activePresetName = session['activePresetName'] as String;
      }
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
      if (session['channelsLayout'] is num) {
        m.channelsLayout = (session['channelsLayout'] as num).toInt().clamp(0, 1);
      }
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
      if (session['asioDriver'] is String) {
        m.config.asioDriver = session['asioDriver'] as String;
      }
      if (session['asioBufSize'] is num) {
        m.config.asioBufSize = (session['asioBufSize'] as num).toInt();
      }
      if (session['asioOutPair'] is num) {
        final pairRaw = (session['asioOutPair'] as num).toInt();
        m.config.asioOutPair = sessionVersion != null && sessionVersion < 8
            ? AppConfig.migrateAsioOutPairV4(pairRaw)
            : pairRaw;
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
        m.setVisualizerConfig(
          VisualizerConfig.fromJson(
            Map<String, dynamic>.from(session['visualizer'] as Map),
          ),
          persistConfig: false,
        );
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
      if (sessionVersion != null && sessionVersion <= 9) {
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
                // 保留其它有效节，并让 v9 据此放弃旧锚点。
                parametersMalformed = true;
              }
            }
          } else {
            parametersMalformed = true;
          }
        }
        if (sessionVersion < 9) {
          // v8 及更早的 comp 段来自旧宏派生语义，不能回放到新压缩器。
          // 显式补 ParamRegistry 默认节，确保空会话/仅 comp 会话也重置
          // 全部压缩器字段，同时保留其它节的旧参数回放。
          params.remove('comp');
          final compSection = ParamRegistry.sections
              .singleWhere((section) => section.name == 'comp');
          params['comp'] = {
            for (final spec in compSection.specs)
              spec.key: spec.defaultValue,
          };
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
      }

      // 仅精确 v9 且参数结构完整时恢复会话保存的锚点/脏标记。v8 及更早、
      // 不支持的分数/非有限/未来版本、以及结构损坏的 v9 均不得回放旧锚点；
      // 统一以当前状态重锚。
      if (sessionVersion == 9 && !parametersMalformed && !applyIncomplete) {
        if (session['appliedPresetFingerprint'] is String) {
          m.appliedPresetFingerprint =
              session['appliedPresetFingerprint'] as String;
        }
        if (session['presetDirty'] is bool) {
          m.presetDirty = session['presetDirty'] as bool;
        }
      } else {
        m.appliedPresetFingerprint = PresetLibrary.fingerprintOf(m);
        m.presetDirty = false;
      }
    } catch (e, st) { swallow(e, st); }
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
