// audio_vaio_bridge.dart — AuraVAIO 常驻桥 FFI（bridge/vaio_bridge/auravaio_bridge.dll）。
//
// 加载策略与 VM/ASIO 桥一致：exe 旁 → engine/ 子目录 → 环境变量
// AURADSP_VAIO_BRIDGE_DLL。控制面调用均在 isolate 线程；RT 由 WASAPI 回调驱动。
//
// P1 收敛：公共导出委托 AudioBridgeCore；本文件只保留 VAIO 专属面
// （vaio_start 的输出设备子串参数）。
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';
import 'dart:io' show Platform;

import 'package:ffi/ffi.dart';

import '../platform/platform_profile.dart';
import 'bridge_manager.dart';
import 'bridge_plugin_ffi.dart';

class AuraVaioBridge implements AudioBridgeCommon {
  final AudioBridgeCore core;

  AuraVaioBridge._(DynamicLibrary dylib)
      : core = AudioBridgeCore(dylib, 'vaio', logTag: 'vaio-ffi');

  DynamicLibrary get dylib => core.dylib;

  @override
  BridgePluginFfi get plugin => core.plugin;

  static AuraVaioBridge? _cached;

  /// 按显式路径打开并校验桥 DLL（测试/诊断用；不写进程缓存）。
  static AuraVaioBridge openPath(String path) {
    final candidate = AuraVaioBridge._(DynamicLibrary.open(path));
    AudioBridgeCore.verifyCoreSymbols(candidate.dylib);
    BridgePluginFfi.assertBridgeAbi(candidate.dylib, 'vaio', path);
    return candidate;
  }

  static AuraVaioBridge load() {
    if (_cached != null) return _cached!;
    final candidates =
        List<String>.of(PlatformProfile.bridgeLibraryCandidates('vaio'));
    final envPath = Platform.environment[PlatformProfile.bridgeEnvVar('vaio')];
    if (envPath != null && envPath.isNotEmpty) candidates.add(envPath);
    Object? lastErr;
    for (final path in candidates) {
      try {
        // APP1-69：打开+核心符号+ABI 全校验通过才写缓存；
        // 失败试下一候选，缓存不毒化、进程内可恢复。
        final candidate = AuraVaioBridge._(DynamicLibrary.open(path));
        AudioBridgeCore.verifyCoreSymbols(candidate.dylib);
        BridgePluginFfi.assertBridgeAbi(candidate.dylib, 'vaio', path);
        _cached = candidate;
        return _cached!;
      } catch (e) {
        lastErr = e;
        continue;
      }
    }
    throw StateError(
        '${candidates.isEmpty ? 'auravaio_bridge' : candidates.first} not found '
        '(tried: ${candidates.join(", ")}) — $lastErr');
  }

  /// 把 AuraVAIO 捕获端点 DeviceFormat 对齐到 App 当前引擎速率/声道。
  /// 0 = 成功/无捕获端点，-1 = 找不到端点，-2 = 设置失败；失败不抛。
  int syncFormats(int rate, int channels) {
    final fn = dylib.lookupFunction<
        Int32 Function(Int32, Int32, Pointer<Uint8>, Int32),
        int Function(int, int, Pointer<Uint8>, int)>('vaio_sync_formats');
    const cap = 256;
    final buf = malloc<Uint8>(cap);
    try {
      return fn(rate, channels, buf, cap);
    } finally {
      malloc.free(buf);
    }
  }

  /// 直接加载桥 DLL 调 `vaio_sync_formats`（不经过 ABI 校验/桥核心），
  /// 供音频泵的独立 isolate 使用；失败返回 -98/-99，不抛。
  static int syncFormatsDirect(int rate, int channels) {
    for (final path in PlatformProfile.bridgeLibraryCandidates('vaio')) {
      try {
        final lib = DynamicLibrary.open(path);
        final fn = lib.lookupFunction<
            Int32 Function(Int32, Int32, Pointer<Uint8>, Int32),
            int Function(int, int, Pointer<Uint8>, int)>('vaio_sync_formats');
        const cap = 256;
        final buf = malloc<Uint8>(cap);
        try {
          return fn(rate, channels, buf, cap);
        } finally {
          malloc.free(buf);
        }
      } catch (e) {
        // swallow: 候选路径逐个试探，DLL 不在该路径是预期结果，换下一个
      }
    }
    return -98;
  }

  /// 检测驱动存在性并获取物理端点列表。
  // cap 32768（细审 R-D L7）：每端点最坏约 380B，8192 在
  // 活动渲染端点 ≳20 个时 native 以 -1 收场、detect 恒
  // null 误报未检测到；32768 覆盖约 80 个端点。
  Map<String, dynamic>? detect() => core.detectJson(32768);

  /// 启动常驻泵。engineDll 传引擎绝对路径；outputEndpointSubstr 为目标物理输出设备子串。
  /// monitorMirror（2026-11-23 B 案；r65 2×2 起语义收敛为
  /// 「VAIO 输出时的 WASAPI 镜像开关」）：开 = 镜像/主路出声。
  /// 经 config 的 mirror 键下发（仅开启时写键）。
  /// outputVaio（r65 S2）：输出轴 = VAIO——处理后音频经驱动
  /// 处理后环交付 VAIO 麦克风，物理端点退为镜像（mirror 决定
  /// 其存在）。经 config 的 outvaio 键下发（仅开启时写键）。
  int start(String engineDll, String params,
          {String outputEndpointSubstr = '',
          bool monitorMirror = true,
          bool outputVaio = false}) =>
      // 端点子串经 config_json 归一，三桥共用 ab_start。
      core.start(
          engineDll,
          params,
          jsonEncode({
            'endpoint': outputEndpointSubstr,
            if (monitorMirror) 'mirror': 1,
            if (outputVaio) 'outvaio': 1,
          }));

  @override
  int stop() => core.stop();

  @override
  // 8192（第五轮 S6）：status 含 enginePath/端点名两个长字符串，
  // S4 又加了 forensics 对象（~230B）——4096 在长路径布局下可能
  // 顶格让原生侧返回 -1、整份 status 丢失，放宽一倍留足余量。
  Map<String, dynamic>? status() => core.statusJson(8192);

  @override
  int setParam(String id, {required bool isFloat, required double value}) =>
      core.setParam(id, isFloat: isFloat, value: value);

  @override
  Map<String, dynamic>? vizRead() => core.vizRead();

  /// 无跨组聚合（VAIO 桥单引擎）：恒 null，调用方保持原帧语义。
  @override
  List<double>? vizChannelPeaks() => null;

  /// VAIO 桥无 PCM tap（同 VM：引擎在 App 自身进程），恒 0。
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
