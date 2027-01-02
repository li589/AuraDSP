// audio_vbridge.dart — VB-Callback 常驻桥 FFI（bridge/vm_bridge/auravm_bridge.dll）。
//
// 与 AuraDspLib.load() 同候选策略：exe 旁 → engine/ 子目录 → 环境变量
// AURADSP_VB_BRIDGE_DLL。刻意不含硬编码开发机路径（产品铁律）。
// 所有调用均在 isolate 线程（控制面），RT 线程只跑 VB 回调本身。
//
// P1 收敛：公共导出（start/stop/status/set_param/viz_read/test_*/bypass/参数回读）
// 全部委托 AudioBridgeCore；本文件只保留 VB 专属面（总线掩码/插件掩码）。
import 'dart:ffi';
import 'dart:typed_data';
import 'dart:io' show Platform;

import '../platform/platform_profile.dart';
import 'bridge_manager.dart';
import 'bridge_plugin_ffi.dart';

typedef _BusMaskC = Int32 Function(Int32);
typedef _BusMaskDart = int Function(int);
typedef _PluginGroupEnableC = Int32 Function(Int32);
typedef _PluginGroupEnableDart = int Function(int);
typedef _AutoProtectC = Int32 Function(Int32);
typedef _AutoProtectDart = int Function(int);

class AuraVmBridge implements AudioBridgeCommon {
  final AudioBridgeCore core;

  AuraVmBridge._(DynamicLibrary dylib)
      : core = AudioBridgeCore(dylib, 'vb', logTag: 'vb-ffi');

  DynamicLibrary get dylib => core.dylib;

  @override
  BridgePluginFfi get plugin => core.plugin;

  late final _BusMaskDart _busMask =
      dylib.lookupFunction<_BusMaskC, _BusMaskDart>('vb_set_bus_mask');
  late final _PluginGroupEnableDart _pluginGroupEnable =
      dylib.lookupFunction<_PluginGroupEnableC, _PluginGroupEnableDart>(
          'vb_plugin_group_enable');
  // Z12（2026-10-23）：超预算自动保护开关。旧桥 DLL 无此导出——调用方
  // 必须 try/catch（isolate 侧已按 "old bridge dll?" 口径兜底）。
  late final _AutoProtectDart _autoProtect =
      dylib.lookupFunction<_AutoProtectC, _AutoProtectDart>(
          'vb_plugin_auto_protect');

  static AuraVmBridge? _cached;

  /// 按显式路径打开并校验桥 DLL（测试/诊断用；不写进程缓存）。
  static AuraVmBridge openPath(String path) {
    final candidate = AuraVmBridge._(DynamicLibrary.open(path));
    AudioBridgeCore.verifyCoreSymbols(candidate.dylib);
    BridgePluginFfi.assertBridgeAbi(candidate.dylib, 'vb', path);
    return candidate;
  }

  static AuraVmBridge load() {
    if (_cached != null) return _cached!;
    final candidates =
        List<String>.of(PlatformProfile.bridgeLibraryCandidates('vm'));
    final envPath = Platform.environment[PlatformProfile.bridgeEnvVar('vm')];
    if (envPath != null && envPath.isNotEmpty) candidates.add(envPath);
    Object? lastErr;
    for (final path in candidates) {
      try {
        // APP1-69：打开+核心符号+ABI 全校验通过才写缓存；
        // 失败试下一候选，缓存不毒化、进程内可恢复。
        final candidate = AuraVmBridge._(DynamicLibrary.open(path));
        AudioBridgeCore.verifyCoreSymbols(candidate.dylib);
        BridgePluginFfi.assertBridgeAbi(candidate.dylib, 'vb', path);
        _cached = candidate;
        return _cached!;
      } catch (e) {
        lastErr = e;
        continue;
      }
    }
    throw StateError(
        '${candidates.isEmpty ? 'auravm_bridge' : candidates.first} not found '
        '(tried: ${candidates.join(", ")}) — $lastErr');
  }

  Map<String, dynamic>? detect() => core.detectJson(2048);

  /// 启动常驻泵。engineDll 传引擎真相源绝对路径（AppModel 经 loadedPath 给）。
  int start(String engineDll, String params) =>
      core.start(engineDll, params, '{}');

  @override
  int stop() => core.stop();

  @override
  Map<String, dynamic>? status() => core.statusJson(2048);

  @override
  int setParam(String id, {required bool isFloat, required double value}) =>
      core.setParam(id, isFloat: isFloat, value: value);

  @override
  Map<String, dynamic>? vizRead() => core.vizRead();

  /// VB 专属：跨总线组合并的逐声道电平（见 ab_viz_channel_peaks）。
  @override
  List<double>? vizChannelPeaks() => core.vizChannelPeaks();

  /// VM 桥无 PCM tap（引擎在 App 自身进程，本地泵直读），恒 0。
  @override
  int pcmRead(Pointer<Float> out, int frames) => core.pcmRead(out, frames);

  @override
  int testStart(int kind,
          {Pointer<Float>? pcm, int frames = 0, int ch = 2, int rate = 0}) =>
      core.testStart(kind, pcm: pcm, frames: frames, ch: ch, rate: rate);

  @override
  int testStop() => core.testStop();

  @override
  int setBypass(bool on) => core.setBypass(on);

  /// 总线掩码：返回生效值，<0=失败。
  int setBusMask(int mask) => _busMask(mask & 0xFF);

  /// 按路插件处理掩码（bit g = 组 g 总线吃插件链）：返回生效值，0=桥未运行。
  int pluginGroupEnable(int mask) => _pluginGroupEnable(mask & 0xFF);

  /// Z12 超预算自动保护开关：on<0 查询，其余置位；返回生效值。
  /// 关闭时桥侧立即恢复用户掩码（若保护已激活）。
  int pluginAutoProtect(int on) => _autoProtect(on);

  @override
  int setParamStr(String id, String text) => core.setParamStr(id, text);

  @override
  int hrtfLoad(Float32List dirs, Float32List left, Float32List right,
          int count, int taps, int rate) =>
      core.hrtfLoad(dirs, left, right, count, taps, rate);

  @override
  int hrtfClear() => core.hrtfClear();

  @override
  int? getIntParam(String id) => core.getIntParam(id);

  @override
  String? getParamStr(String id) => core.getParamStr(id);
}
