// bridge_manager.dart — 桥注册表 + 生命周期 + 统一桥契约（DSP↔桥解耦 P1）
//
// 目标（docs/10-架构/桥惰性加载与全后端静音门控及DSP解耦落地方案-2026-10-29.md）：
//   1. 「用到哪个后端才启用哪个」：注册表按 id 惰性 load，未选中的桥全程不 open；
//   2. 三桥同构面收敛为 AudioBridgeCommon，isolate 不再按后端写三份分支；
//   3. 桥专属面（start 参数、VB 掩码等）仍留在各自绑定类，避免为统一而统一。
//
// 驻留策略：Dart 侧没有 FreeLibrary/dlclose 能力，且桥会持有第三方 DLL
// （VoicemeeterRemote64.dll / ASIO 驱动等）引用——stop 后仅停会话、DLL 驻留
// 是唯一安全策略（与方案 §2.1 默认一致；`AURADSP_BRIDGE_UNLOAD` 无法从 Dart
// 实现，不做半吊子开关）。
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../platform/platform_profile.dart';
import 'auradsp_ffi.dart' show Status, VizFrame;
import 'audio_abridge.dart';
import 'audio_bridge.dart' show abStart;
import 'audio_vaio_bridge.dart';
import 'audio_vbridge.dart';
import 'bridge_plugin_ffi.dart';
import 'debug_log.dart';
import 'local_channel_policy.dart';

import '../core/error_sink.dart';

/// 三桥（VM/ASIO/VAIO）及未来平台桥的最小公共控制面。
///
/// 只收录「语义完全同构」的导出；detect/start 的参数与返回形状各桥不同，
/// 留在各自绑定类里。
abstract interface class AudioBridgeCommon {
  BridgePluginFfi get plugin;

  Map<String, dynamic>? status();

  int stop();

  int setParam(String id, {required bool isFloat, required double value});

  int setParamStr(String id, String text);

  /// 用户 HRIR profile 下发到桥内引擎句柄（W-07）。返回已应用引擎数
  /// （>=0；0=桥已保存待建句柄），<0=参数非法/失败/旧桥缺符号。
  int hrtfLoad(Float32List dirs, Float32List left, Float32List right,
      int count, int taps, int rate);

  /// 清除桥内 HRIR profile。0=成功，<0=失败/旧桥缺符号。
  int hrtfClear();

  int setBypass(bool on);

  Map<String, dynamic>? vizRead();

  /// 跨组聚合的逐声道电平（dBFS）。仅 VB 桥实现：它把每条 Voicemeeter
  /// 输出总线当作独立引擎组，viz 帧只能来自"最热的一组"，其余声道的
  /// 电平必须靠原生侧逐组取峰值合并。无该能力的桥返回 null（调用方
  /// 保持原帧语义，不得用零填充冒充）。
  List<double>? vizChannelPeaks();

  /// 桥内引擎的处理后立体声 PCM（L/R 交织 float32）。真值仅 ASIO 桥
  /// 提供（Client 形态下引擎在 DAW 进程内）；VM/VAIO 与旧桥恒返回 0，
  /// 调用方必须据此降级为输入快照，不得把零填充当处理后音频。
  int pcmRead(Pointer<Float> out, int frames);

  int testStart(int kind,
      {Pointer<Float>? pcm, int frames, int ch, int rate});

  int testStop();

  int? getIntParam(String id);

  String? getParamStr(String id);
}

typedef _DetectC = Int32 Function(Pointer<Utf8>, Int32);
typedef _DetectDart = int Function(Pointer<Utf8>, int);
typedef _StopC = Int32 Function();
typedef _StopDart = int Function();
typedef _StatusC = Int32 Function(Pointer<Utf8>, Int32);
typedef _StatusDart = int Function(Pointer<Utf8>, int);
typedef _SetParamC = Int32 Function(Pointer<Utf8>, Int32, Pointer<Void>);
typedef _SetParamDart = int Function(Pointer<Utf8>, int, Pointer<Void>);
typedef _VizReadC = Int32 Function(Pointer<Void>, Int32);
typedef _VizReadDart = int Function(Pointer<Void>, int);
typedef _ChPeaksC = Int32 Function(Pointer<Float>, Int32);
typedef _ChPeaksDart = int Function(Pointer<Float>, int);
typedef _PcmReadC = Int32 Function(Pointer<Float>, Int32);
typedef _PcmReadDart = int Function(Pointer<Float>, int);
typedef _TestStartC = Int32 Function(Int32, Pointer<Float>, Int32, Int32, Int32,);
typedef _TestStartDart = int Function(int, Pointer<Float>, int, int, int);
typedef _TestStopC = Int32 Function();
typedef _TestStopDart = int Function();
typedef _BypassC = Int32 Function(Int32);
typedef _BypassDart = int Function(int);
typedef _SetParamStrC = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32);
typedef _SetParamStrDart = int Function(Pointer<Utf8>, Pointer<Utf8>, int);
typedef _HrtfLoadC = Int32 Function(
    Pointer<Float>, Pointer<Float>, Pointer<Float>, Int32, Int32, Int32);
typedef _HrtfLoadDart = int Function(
    Pointer<Float>, Pointer<Float>, Pointer<Float>, int, int, int);
typedef _HrtfClearC = Int32 Function();
typedef _HrtfClearDart = int Function();
typedef _GetParamC = Int32 Function(Pointer<Utf8>, Int32, Pointer<Void>);
typedef _GetParamDart = int Function(Pointer<Utf8>, int, Pointer<Void>);
typedef _GetParamStrC = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32);
typedef _GetParamStrDart = int Function(Pointer<Utf8>, Pointer<Utf8>, int);

/// 桥 setParam 成功判据（APP1-131）：VB 返回生效路数（>0 成功，
/// 0=无引擎生效、负=错误）；ASIO/VAIO 返回状态码（0 成功、负失败）。
bool bridgeSetParamOk(String? bridgeId, int rc) =>
    bridgeId == 'vm' ? rc > 0 : rc == 0;

/// 桥 setParamStr 成功判据（APP1-131）：VB 返回生效路数（>0）；
/// ASIO/VAIO 返回状态码（0 成功，含 VAIO 空串清除）。
bool bridgeSetParamStrOk(String? bridgeId, int rc) =>
    bridgeId == 'vm' ? rc > 0 : rc == 0;

/// RV27-A-03：桥侧未生效是否算「真失败」需分侧提示。VB rc=0 是
/// 无客户端引擎在服（待机常态，镜像会在客户端接入时回放），
/// 不算失败、不提示；负 rc / 异常 / ASIO·VAIO 非零才是真失败。
bool bridgeFailureIsReal(String? bridgeId, int? rc, Object? error) =>
    error != null || rc == null || rc < 0 || bridgeId != 'vm';

/// M8（2026-12-25 owner 裁定 A）：桥模式独立应用。
/// 本地引擎与桥引擎是两套句柄，本地失败不得阻断桥；只要桥成功，
/// 字符串参数即视为已应用（用于镜像/状态回执），同时保留本地 rc 供诊断。
///
/// RV27-A-03：回执分侧——ok 仍为任一侧成功（M8 语义不变），但
/// localOk/bridgeFailed 必须随回执上送状态层分侧呈现，单侧失败
/// 不得被合并布尔掩盖；镜像分侧记账见 audio_isolate 的
/// localStrStale（桥成功本地失败时退桥重放）。
({bool ok, bool bridgeApplied, bool localOk, bool bridgeFailed}) resolveBridgeStringResult({
  required int localRc,
  required String? bridgeId,
  required int? bridgeRc,
  required String? bridgeError,
}) {
  final localOk = localRc == Status.ok;
  final bridgeRequested = bridgeId != null && bridgeId.isNotEmpty;
  final bridgeApplied = bridgeRequested &&
      bridgeError == null &&
      bridgeRc != null &&
      bridgeSetParamStrOk(bridgeId, bridgeRc);
  return (ok: localOk || bridgeApplied, bridgeApplied: bridgeApplied,
    localOk: localOk,
    bridgeFailed: bridgeRequested &&
        !bridgeApplied &&
        bridgeFailureIsReal(bridgeId, bridgeRc, bridgeError),);
}

/// 原生读数钳制（APP1-130）：返回值不得超过调用方缓冲容量，
/// 负数/零归零——桥/引擎回归时防堆越界读。
int clampBridgeReadCount(int n, int cap) =>
    cap <= 0 || n <= 0 ? 0 : (n > cap ? cap : n);

/// 三桥共用 FFI 实现：公共面按常量 `ab_*` 绑定（过渡期清理后唯一导出面），
/// 方法体与旧三份拷贝逐字同构。绑定类只保留「桥专属导出」。
class AudioBridgeCore {
  AudioBridgeCore(this.dylib, this.prefix, {String? logTag})
      : logTag = logTag ?? '$prefix-ffi';

  /// APP1-69：核心符号在场校验（缺失即抛，load 据此试下一
  /// 候选且不写缓存——校验失败的 DLL 不毒化进程内缓存）。
  static void verifyCoreSymbols(DynamicLibrary dylib) {
    for (final sym in const [
      'ab_detect',
      'ab_stop',
      'ab_status',
      'ab_set_param',
      'ab_viz_read',
    ]) {
      dylib.lookup<NativeFunction<Void Function()>>(sym);
    }
  }

  final DynamicLibrary dylib;

  /// 旧前缀（'vb' / 'asio' / 'vaio'）：桥专属导出 + 插件槽面。
  final String prefix;

  /// 统一启动（configJson 承载桥专属宿主参数）。
  int start(String engineDll, String params, String configJson) =>
      abStart(dylib, engineDll, params, configJson);

  /// 错误/异常节流日志 tag（沿用旧值：vb-ffi / ab-ffi / vaio-ffi）。
  final String logTag;

  late final BridgePluginFfi plugin = BridgePluginFfi(dylib, prefix);
  late final _DetectDart _detect =
      dylib.lookupFunction<_DetectC, _DetectDart>('ab_detect',);
  late final _StopDart _stop =
      dylib.lookupFunction<_StopC, _StopDart>('ab_stop',);
  late final _StatusDart _status =
      dylib.lookupFunction<_StatusC, _StatusDart>('ab_status',);
  late final _SetParamDart _setParam =
      dylib.lookupFunction<_SetParamC, _SetParamDart>('ab_set_param');
  late final _VizReadDart _vizRead =
      dylib.lookupFunction<_VizReadC, _VizReadDart>('ab_viz_read');

  /// `ab_pcm_read` 是可选导出（当前仅 ASIO 桥实现）：VM/VAIO 与旧桥
  /// 没有该符号，缺失即永久降级为「无桥内 PCM」。首次访问探测一次，
  /// 结果缓存——不能让每次 viz 节流都走异常路径。
  _PcmReadDart? _pcmRead;
  bool _pcmReadProbed = false;

  _PcmReadDart? get _pcmReadFn {
    if (!_pcmReadProbed) {
      _pcmReadProbed = true;
      try {
        _pcmRead =
            dylib.lookupFunction<_PcmReadC, _PcmReadDart>('ab_pcm_read');
      } catch (e, st) {
        swallow(e, st);
        _pcmRead = null;
      }
    }
    return _pcmRead;
  }
  late final _TestStartDart _testStart = dylib
      .lookupFunction<_TestStartC, _TestStartDart>('ab_test_start');
  late final _TestStopDart _testStop =
      dylib.lookupFunction<_TestStopC, _TestStopDart>('ab_test_stop');
  late final _BypassDart _bypass =
      dylib.lookupFunction<_BypassC, _BypassDart>('ab_bypass',);
  late final _SetParamStrDart _setParamStr = dylib.lookupFunction<
      _SetParamStrC, _SetParamStrDart>('ab_set_param_str');
  late final _GetParamDart _getParam =
      dylib.lookupFunction<_GetParamC, _GetParamDart>('ab_get_param');
  late final _GetParamStrDart _getParamStr = dylib.lookupFunction<
      _GetParamStrC, _GetParamStrDart>('ab_get_param_str');

  /// 原始 detect JSON（各桥自行解释形状）。
  Map<String, dynamic>? detectJson(int cap) {
    final buf = malloc<Uint8>(cap).cast<Utf8>();
    try {
      final n = _detect(buf, cap);
      // 长度钳制（防御纵深）：原生侧契约违例（n > cap）时按失败
      // 处理，绝不按 n 越界读 malloc 缓冲——越界读是堆损坏/闪退
      // 级隐患，三桥当前实现均守约，此钳制防未来回归。
      if (n <= 0 || n > cap) return null;
      return jsonDecode(buf.toDartString(length: n)) as Map<String, dynamic>?;
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return null;
    } finally {
      malloc.free(buf);
    }
  }

  int stop() => _stop();

  Map<String, dynamic>? statusJson(int cap) {
    final buf = malloc<Uint8>(cap).cast<Utf8>();
    try {
      final n = _status(buf, cap);
      if (n <= 0 || n > cap) return null; // 长度钳制，同 detectJson
      return jsonDecode(buf.toDartString(length: n)) as Map<String, dynamic>?;
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return null;
    } finally {
      malloc.free(buf);
    }
  }

  int setParam(String id, {required bool isFloat, required double value}) {
    final idp = id.toNativeUtf8();
    try {
      if (isFloat) {
        final vp = malloc<Float>();
        try {
          vp.value = value;
          return _setParam(idp.cast(), 1, vp.cast());
        } finally {
          malloc.free(vp);
        }
      } else {
        final vp = malloc<Int32>();
        try {
          vp.value = value.toInt();
          return _setParam(idp.cast(), 0, vp.cast());
        } finally {
          malloc.free(vp);
        }
      }
    } finally {
      malloc.free(idp);
    }
  }

  /// `ab_viz_channel_peaks` 是可选导出（当前仅 VM/VB 桥实现）：其他桥没有
  /// 该符号，缺失即永久降级为"只显示最热组"。首次访问探测一次并缓存。
  _ChPeaksDart? _chPeaks;
  bool _chPeaksProbed = false;

  _ChPeaksDart? get _chPeaksFn {
    if (!_chPeaksProbed) {
      _chPeaksProbed = true;
      try {
        _chPeaks = dylib.lookupFunction<_ChPeaksC, _ChPeaksDart>(
            'ab_viz_channel_peaks',);
      } catch (e, st) {
        swallow(e, st);
        _chPeaks = null;
      }
    }
    return _chPeaks;
  }

  /// 跨组聚合的逐声道电平（dBFS）。null = 该桥无此能力或桥未运行。
  List<double>? vizChannelPeaks() {
    final fn = _chPeaksFn;
    if (fn == null) return null;
    final buf = malloc<Float>(8);
    try {
      final n = fn(buf, 8);
      if (n <= 0 || n > 8) return null;
      return List<double>.generate(n, (i) => buf[i].toDouble());
    } catch (e, st) {
      // DIS-3（2026-11-30 增量审查）：本方法按可视化帧率被调用，
      // 是热路径——与同文件其余出口一致走节流留痕，此前裸
      // swallow 在 FFI 持续失败时会按帧率刷日志。
      swallowThrottled(e, st, logTag);
      return null;
    } finally {
      malloc.free(buf);
    }
  }

  /// 读可视化帧，返回与 isolate viz 事件同形 map（调用方节流）。
  Map<String, dynamic>? vizRead() {
    final buf = malloc<VizFrame>(4);
    try {
      final n = clampBridgeReadCount(_vizRead(buf.cast(), 4), 4);
      if (n <= 0) return null;
      final fr = (buf + (n - 1)).ref;
      return {
        'spectrum': fr.spectrumToList(),
        'eqIn': fr.eqInSpectrumToList(),
        'l': fr.levelLDbfs,
        'r': fr.levelRDbfs,
        'stageL': fr.stageLevelsLToList(),
        'stageR': fr.stageLevelsRToList(),
        'inputInL': fr.inputLevelInL,
        'inputInR': fr.inputLevelInR,
        'inputOutL': fr.inputLevelOutL,
        'inputOutR': fr.inputLevelOutR,
        // [Phase B 多声道电平] per-channel 遥测（与 isolate 主路径同形）
        'chCount': fr.channelCount,
        'chLevels': fr.channelLevelsToList(),
        'stageCh': fr.stageChLevelsTelemetry(),
        'ts': fr.timestampMs,
        'seq': fr.seq,
      };
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return null;
    } finally {
      malloc.free(buf);
    }
  }

  /// 读桥内引擎的处理后立体声 PCM（L/R 交织 float32）。
  /// [out] 容量至少 `frames * 2` 个 float。返回实际帧数；0=桥未运行/
  /// 无引擎/该桥无 PCM tap（旧桥或 VM/VAIO），调用方必须回落输入快照，
  /// 不得把零填充当处理后音频。
  int pcmRead(Pointer<Float> out, int frames) {
    final fn = _pcmReadFn;
    if (fn == null || frames <= 0) return 0;
    try {
      return clampBridgeReadCount(fn(out, frames), frames);
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return 0;
    }
  }

  /// 测试注入：kind 1=正弦440 2=粉噪 3=文件（pcm 交织立体声 float32）。
  /// bridge 内拷贝，返回后调用方可释放。
  int testStart(int kind,
      {Pointer<Float>? pcm, int frames = 0, int ch = 2, int rate = 0,}) {
    final p = pcm ?? nullptr;
    return _testStart(kind, p, frames, ch, rate);
  }

  int testStop() => _testStop();

  int setBypass(bool on) => _bypass(on ? 1 : 0);

  /// `ab_hrtf_load` / `ab_hrtf_clear` 是 W-07 可选导出：旧桥缺失时永久
  /// 降级返回 -3（不抛异常），首次访问探测一次并缓存。
  _HrtfLoadDart? _hrtfLoadFnCache;
  bool _hrtfLoadProbed = false;
  _HrtfLoadDart? get _hrtfLoadFn {
    if (!_hrtfLoadProbed) {
      _hrtfLoadProbed = true;
      try {
        _hrtfLoadFnCache = dylib.lookupFunction<_HrtfLoadC, _HrtfLoadDart>(
            'ab_hrtf_load');
      } catch (e, st) {
        swallow(e, st);
        _hrtfLoadFnCache = null;
      }
    }
    return _hrtfLoadFnCache;
  }

  _HrtfClearDart? _hrtfClearFnCache;
  bool _hrtfClearProbed = false;
  _HrtfClearDart? get _hrtfClearFn {
    if (!_hrtfClearProbed) {
      _hrtfClearProbed = true;
      try {
        _hrtfClearFnCache = dylib.lookupFunction<_HrtfClearC, _HrtfClearDart>(
            'ab_hrtf_clear');
      } catch (e, st) {
        swallow(e, st);
        _hrtfClearFnCache = null;
      }
    }
    return _hrtfClearFnCache;
  }

  int hrtfLoad(Float32List dirs, Float32List left, Float32List right,
      int count, int taps, int rate) {
    final fn = _hrtfLoadFn;
    if (fn == null) return -3;
    if (dirs.isEmpty || left.isEmpty || right.isEmpty) return -2;
    final dp = malloc<Float>(dirs.length);
    final lp = malloc<Float>(left.length);
    final rp = malloc<Float>(right.length);
    try {
      dp.asTypedList(dirs.length).setAll(0, dirs);
      lp.asTypedList(left.length).setAll(0, left);
      rp.asTypedList(right.length).setAll(0, right);
      return fn(dp, lp, rp, count, taps, rate);
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return -3;
    } finally {
      malloc.free(dp);
      malloc.free(lp);
      malloc.free(rp);
    }
  }

  int hrtfClear() {
    final fn = _hrtfClearFn;
    if (fn == null) return -3;
    try {
      return fn();
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return -3;
    }
  }

  /// 字符串参数（liveprog.code / arbmag.string）：返回成功 handle 数/0 语义
  /// 由各桥定义，<0=失败。
  int setParamStr(String id, String text) {
    final idp = id.toNativeUtf8();
    final tp = text.toNativeUtf8();
    try {
      return _setParamStr(idp.cast(), tp.cast(), tp.length);
    } finally {
      malloc.free(idp);
      malloc.free(tp);
    }
  }

  /// int 参数回读（group0），失败返回 null。
  int? getIntParam(String id) {
    final idp = id.toNativeUtf8();
    final vp = malloc<Int32>();
    try {
      final rc = _getParam(idp.cast(), 0, vp.cast());
      return rc == 0 ? vp.value : null;
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return null;
    } finally {
      malloc.free(idp);
      malloc.free(vp);
    }
  }

  /// 字符串参数回读（group0），失败返回 null。
  String? getParamStr(String id) {
    final idp = id.toNativeUtf8();
    final buf = malloc<Uint8>(1024 * 1024 + 1).cast<Utf8>();
    try {
      final n = _getParamStr(idp.cast(), buf, 1024 * 1024 + 1);
      if (n <= 0 || n > 1024 * 1024 + 1) return null; // 长度钳制，同上
      return buf.toDartString(length: n);
    } catch (e, st) {
      swallowThrottled(e, st, logTag);
      return null;
    } finally {
      malloc.free(idp);
      malloc.free(buf);
    }
  }
}

/// 桥注册项：未来平台（Linux/Android/…）新增后端 = 实现契约 + 注册一项，
/// 不动引擎、不动 UI（方案 §4.3）。
class BridgeDesc {
  const BridgeDesc({
    required this.id,
    required this.displayName,
    required this.dllName,
    required this.envVar,
    required this.prefix,
    required this.load,
  });

  /// 稳定标识（'vm' / 'asio' / 'vaio'），命令与事件按它分派。
  final String id;
  final String displayName;

  /// 产品打包名（诊断/文档用；实际候选路径由各绑定类负责）。
  final String dllName;
  final String envVar;

  /// 导出前缀（过渡期；P5 统一 ab_* 后由绑定内部切换）。
  final String prefix;
  final AudioBridgeCommon Function() load;
}

/// 内置三桥。刻意不 const：`load` 是各绑定类的静态方法，避免跨文件常量环。
List<BridgeDesc> builtinBridgeDescs() => [
      BridgeDesc(
        id: 'vm',
        displayName: 'Voicemeeter',
        dllName: PlatformProfile.bridgeLibraryName('vm'),
        envVar: PlatformProfile.bridgeEnvVar('vm'),
        prefix: 'vb',
        load: AuraVmBridge.load,
      ),
      BridgeDesc(
        id: 'asio',
        displayName: 'ASIO',
        dllName: PlatformProfile.bridgeLibraryName('asio'),
        envVar: PlatformProfile.bridgeEnvVar('asio'),
        prefix: 'asio',
        load: AuraAsioBridge.load,
      ),
      BridgeDesc(
        id: 'vaio',
        displayName: 'AuraVAIO',
        dllName: PlatformProfile.bridgeLibraryName('vaio'),
        envVar: PlatformProfile.bridgeEnvVar('vaio'),
        prefix: 'vaio',
        load: AuraVaioBridge.load,
      ),
    ];

/// 桥插件槽会话镜像（path/id/bypass/stage/channels）。
///
/// 桥各自持有独立引擎；Dart 在命令到达时同步记下，桥 start 成功后回放，
/// 桥 stop 后同步回本地引擎。插件内部旋钮值不在镜像内（已知 MVP 限制）。
class PluginSlotCfg {
  bool loaded = false;
  String path = '';
  String id = '';
  bool bypass = false;
  int stage = 3;
  int channels = 0xFF;
}

/// 桥启动回放的共享实现：音频 isolate 同步调用（测试/兼容）与控制面
/// worker 的 replaySession op 共用同一套钳制/跳过/成功判据，避免两处漂移。
/// [bridgeId] 显式传入（worker 内没有 BridgeManager.activeId 记账）。
void replayBridgeSession(
  AudioBridgeCommon b, {
  required String bridgeId,
  required Map<String, ({bool isFloat, double value})> params,
  required Map<String, String> paramsStr,
  required bool bypass,
  int capabilityCh = 8,
  Set<String> skipStringIds = const <String>{},
}) {
  final tag = bridgeId.isEmpty ? '?' : bridgeId;
  var n = 0;
  var failed = 0;
  var skipped = 0;
  ({bool isFloat, double value})? lpEnable;
  for (final e in params.entries) {
    // 脚本"已应用"位必须排在代码之后（加载顺序：效果器 → 编译 → 已应用）。
    // 仅编译未应用时镜像里没有 enable=1，这里也就不会隐式启用。
    if (e.key == 'liveprog.enable') {
      lpEnable = e.value;
      continue;
    }
    final value = e.key == 'channels.count'
        ? clampChannelsToCapability(e.value.value.toInt(), capabilityCh,)
            .toDouble()
        : e.value.value;
    final rc = b.setParam(e.key, isFloat: e.value.isFloat, value: value);
    // APP1-131：只计真成功，失败留痕（此前恒增计数、静默未生效）。
    if (bridgeSetParamOk(bridgeId, rc)) {
      ++n;
    } else {
      ++failed;
      dbgLog('bridge($tag): replay setParam ${e.key} rc=$rc');
    }
  }
  var ns = 0;
  for (final e in paramsStr.entries) {
    if (skipStringIds.contains(e.key)) {
      ++skipped;
      continue;
    }
    final rc = b.setParamStr(e.key, e.value);
    if (bridgeSetParamStrOk(bridgeId, rc)) {
      ++ns;
    } else {
      ++failed;
      dbgLog('bridge($tag): replay setParamStr ${e.key} rc=$rc');
    }
  }
  if (lpEnable != null) {
    final rc = b.setParam('liveprog.enable',
        isFloat: lpEnable.isFloat, value: lpEnable.value,);
    if (bridgeSetParamOk(bridgeId, rc)) {
      ++n;
    } else {
      ++failed;
      dbgLog('bridge($tag): replay liveprog.enable rc=$rc');
    }
  }
  final bypassRc = b.setBypass(bypass);
  if (!bridgeSetParamOk(bridgeId, bypassRc)) ++failed;
  dbgLog('bridge($tag): replay params=$n str=$ns '
      'skipped=$skipped failed=$failed bypass=$bypass rc=$bypassRc',);
}

/// 桥生命周期与互斥的唯一入口（音频 isolate 内使用）。
///
/// - [load]：注册项惰性 load；DLL 驻留（见文件头）。
/// - [switchTo]/[clearActive]/[isActive]：当前真正出声的后端（null = WASAPI
///   本地路径）唯一记账；isolate 不再维护按后端三份 bool。
/// - 镜像回放：参数/字符串/插件三份复制粘贴收敛为一次调用。
class BridgeManager {
  BridgeManager({List<BridgeDesc>? descs})
      : _descs = {for (final d in (descs ?? builtinBridgeDescs())) d.id: d};

  final Map<String, BridgeDesc> _descs;
  final Map<String, AudioBridgeCommon> _instances = {};

  AudioBridgeCommon? _active;
  String? _activeId;
  int _generation = 0;

  AudioBridgeCommon? get active => _active;
  String? get activeId => _activeId;

  /// 活动桥切换/清除代际（APP1-20 修法二）：编译在途期间桥切换或重启时，
  /// 回执侧据此判断是否需要向当前桥补发字符串参数。
  int get generation => _generation;

  /// 当前出声后端是否为 [id]（isolate 的唯一真相源；不再维护三份 bool）。
  bool isActive(String id) => _activeId == id && _active != null;

  /// 已加载的桥实例（DLL 驻留：stop 不删表）。收尾时逐实例停会话用。
  Iterable<AudioBridgeCommon> get loadedBridges => _instances.values;

  BridgeDesc? descOf(String id) => _descs[id];

  /// 取绑定实例；首次调用才 `DynamicLibrary.open`（惰性加载）。
  /// 加载失败抛出（调用方转成 *status note，与旧行为一致）。
  /// DLL 驻留：stop 后再次进入直接复用同一实例。
  T load<T extends AudioBridgeCommon>(String id) {
    final existing = _instances[id];
    if (existing != null) return existing as T;
    final desc = _descs[id];
    if (desc == null) throw StateError('unknown bridge: $id');
    final inst = desc.load();
    _instances[id] = inst;
    return inst as T;
  }

  /// 切换当前出声后端。调用方必须已停掉旧桥（音频 isolate 的
  /// stopOtherBridges 收口）；这里只做唯一记账，意外叠加时留痕——D4-a 不允许
  /// 两路同时出声，出现即说明切换路径有 bug。
  void switchTo(String id, AudioBridgeCommon bridge) {
    final prev = _activeId;
    if (prev != null && prev != id) {
      dbgLog('bridge: switchTo $prev -> $id without stop');
    }
    _activeId = id;
    _active = bridge;
    _generation++;
  }

  /// 清除当前后端（仅当仍是该实例时），stop 路径专用。
  void clearActive(AudioBridgeCommon bridge) {
    if (identical(_active, bridge)) {
      _active = null;
      _activeId = null;
      _generation++;
    }
  }

  /// 桥 start 成功后按镜像回放浮点参数 + 字符串参数 + 旁路态。
  /// [capabilityCh] 为当前输出路径声道能力：channels.count 镜像
  /// 存用户原值，回放必须下发钳制生效值（APP1-14），否则能力
  /// 钳制被回放绕过、且同值短路使钳制永不补发。
  void replaySession(AudioBridgeCommon b, {
    required Map<String, ({bool isFloat, double value})> params,
    required Map<String, String> paramsStr,
    required bool bypass,
    int capabilityCh = 8,
    Set<String> skipStringIds = const <String>{},
  }) {
    replayBridgeSession(
      b,
      bridgeId: _activeId ?? '',
      params: params,
      paramsStr: paramsStr,
      bypass: bypass,
      capabilityCh: capabilityCh,
      skipStringIds: skipStringIds,
    );
  }

  /// 桥 start 成功后按插件槽镜像回放（桥内引擎是新建的空状态）。
  /// [send] 用于把回执事件发回主 isolate（事件名/字段与旧实现一致）。
  void replayPluginMirror(AudioBridgeCommon b,
      List<PluginSlotCfg> slots, void Function(Map<String, dynamic>) send,) {
    final pb = b.plugin;
    var ok = 0;
    var failed = 0;
    for (var i = 0; i < slots.length; ++i) {
      final c = slots[i];
      if (!c.loaded) continue;
      final rc = pb.load(i, c.path, id: c.id);
      if (rc == 1) {
        // APP1-131：setter 返回码（1=成功）必须查；失败不回读
        // 覆盖镜像（回读是桥内默认值，会把用户镜像冲掉），
        // 事件 rc 如实报 0 让 UI 知道未完全生效。
        final chRc = pb.setChannels(i, c.channels);
        final stageRc = pb.setInsertStage(i, c.stage);
        final bypassRc = pb.setBypass(i, c.bypass);
        final settersOk = chRc == 1 && stageRc == 1 && bypassRc == 1;
        if (!settersOk) {
          dbgLog('plugin: bridge replay slot $i setter rc '
              'ch=$chRc stage=$stageRc bypass=$bypassRc',);
          ++failed;
        } else {
          c.stage = pb.getInsertStage(i);
          c.bypass = pb.getBypass(i);
          c.channels = pb.getChannels(i);
        }
        ++ok;
        send({
          'evt': 'pluginSlotLoaded',
          'slot': i,
          'path': c.path,
          'rc': settersOk ? 1 : 0,
          'status': pb.getStatus(i),
          'stage': c.stage,
          'busy': false,
        });
        send({
          'evt': 'pluginSlotBypass',
          'slot': i,
          'bypass': c.bypass,
          'rc': settersOk ? 1 : 0,
          'status': pb.getStatus(i),
        });
      } else {
        c.loaded = false;
        ++failed;
        send({
          'evt': 'pluginSlotLoaded',
          'slot': i,
          'path': c.path,
          'rc': 0,
          'status': pb.getStatus(i),
          'stage': 3,
          'busy': false,
        });
      }
    }
    dbgLog('plugin: bridge replay ok=$ok failed=$failed');
  }
}


