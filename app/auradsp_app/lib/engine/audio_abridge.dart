// audio_abridge.dart — ASIO 常驻桥 FFI（bridge/asio_bridge/auraasio_bridge.dll）。
//
// 加载策略与 VM 桥一致：exe 旁 → engine/ 子目录 → 环境变量
// AURADSP_ASIO_BRIDGE_DLL。控制面调用均在 isolate 线程；RT 由驱动回调驱动。
//
// P1 收敛：公共导出委托 AudioBridgeCore；本文件只保留 ASIO 专属面
// （驱动清单 detect 形状 + start 的宿主参数映射）。
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';
import 'dart:io' show Platform;

import '../platform/platform_profile.dart';
import 'bridge_manager.dart';
import 'bridge_plugin_ffi.dart';

class AuraAsioBridge implements AudioBridgeCommon {
  final AudioBridgeCore core;

  AuraAsioBridge._(DynamicLibrary dylib)
      : core = AudioBridgeCore(dylib, 'asio', logTag: 'ab-ffi');

  DynamicLibrary get dylib => core.dylib;

  @override
  BridgePluginFfi get plugin => core.plugin;

  static AuraAsioBridge? _cached;

  /// 按显式路径打开并校验桥 DLL（测试/诊断用；不写进程缓存）。
  static AuraAsioBridge openPath(String path) {
    final candidate = AuraAsioBridge._(DynamicLibrary.open(path));
    AudioBridgeCore.verifyCoreSymbols(candidate.dylib);
    BridgePluginFfi.assertBridgeAbi(candidate.dylib, 'asio', path);
    return candidate;
  }

  static AuraAsioBridge load() {
    if (_cached != null) return _cached!;
    final candidates =
        List<String>.of(PlatformProfile.bridgeLibraryCandidates('asio'));
    final envPath = Platform.environment[PlatformProfile.bridgeEnvVar('asio')];
    if (envPath != null && envPath.isNotEmpty) candidates.add(envPath);
    Object? lastErr;
    for (final path in candidates) {
      try {
        // APP1-69：打开+核心符号+ABI 全校验通过才写缓存；
        // 失败试下一候选，缓存不毒化、进程内可恢复。
        final candidate = AuraAsioBridge._(DynamicLibrary.open(path));
        AudioBridgeCore.verifyCoreSymbols(candidate.dylib);
        BridgePluginFfi.assertBridgeAbi(candidate.dylib, 'asio', path);
        _cached = candidate;
        return _cached!;
      } catch (e) {
        lastErr = e;
        continue;
      }
    }
    throw StateError(
        '${candidates.isEmpty ? 'auraasio_bridge' : candidates.first} not found '
        '(tried: ${candidates.join(", ")}) — $lastErr');
  }

  /// 驱动清单（UTF-8 显示名列表；桥内持有 SDK load 键映射）。
  /// 返回 null = 桥加载失败/枚举失败；空 list = 注册表无 ASIO 驱动。
  List<Map<String, dynamic>>? detect() {
    // cap 16384（细审 R-D L7 同口径留量）：驱动条目约
    // 200B，4096 在 ≳20 个 ASIO 驱动时溢出恒失败。
    final raw = core.detectJson(16384);
    final drivers = raw?['drivers'] as List?;
    if (drivers == null) return null;
    return [for (final d in drivers) Map<String, dynamic>.from(d as Map)];
  }

  /// 启动常驻桥。[driver] 为 detect 的 name（UTF-8 显示名）；[engineDll]
  /// 传引擎真相源绝对路径（空串=桥内自动搜索）；[paramsJson] 同 bridge 格式
  /// "id=f1.5;id2=i3"；[bufSize]<=0 用驱动 preferredSize；[outPair] 为
  /// 输出块起始声道，<0 按 0；[channels] ∈ {2,4,6,8} 为 io 声道数（B2c，桥按
  /// 驱动能力自动降级并把引擎 channels.count 对齐到此值）。
  int start(String driver,
      {String engineDll = '',
      String paramsJson = '',
      int bufSize = 0,
      int outPair = 0,
      int channels = 2}) {
    // 驱动名/缓冲档/输出声道对经 config_json 归一，三桥共用 ab_start。
    return core.start(
        engineDll,
        paramsJson,
        jsonEncode({
          'driver': driver,
          'bufSize': bufSize,
          'outPair': outPair,
          'channels': channels,
        }));
  }

  @override
  int stop() => core.stop();

  @override
  // cap 4096（S3）：asiostatus 增 daw* 遥测转读字段（DAW 在场/
  // 已处理帧/峰值/汇端点），2048 在长驱动名/长端点 id 下会溢出
  // 致整帧状态丢失，放宽一档。
  Map<String, dynamic>? status() => core.statusJson(4096);

  @override
  int setParam(String id, {required bool isFloat, required double value}) =>
      core.setParam(id, isFloat: isFloat, value: value);

  @override
  Map<String, dynamic>? vizRead() => core.vizRead();

  /// 无跨组聚合（ASIO 桥单引擎）：恒 null，调用方保持原帧语义。
  @override
  List<double>? vizChannelPeaks() => null;

  /// 桥内引擎的处理后立体声 PCM（L/R 交织）。仅 ASIO Client 形态有意义：
  /// DAW 打开本驱动时 App 没有自己的引擎句柄，projectM 的喂入只能经桥取。
  /// 旧桥/引擎无 `ab_pcm_read` 时返回 0，调用方回落输入快照。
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
