// pulse_context.dart —— Linux PulseAudio 服务端管理（异步 API 的同步门面）。
//
// 用途（ADR-012 D-5 的 virtual / driver 两模式）：
//   - virtual：查/加载 module-null-sink 虚拟设备（sink 名 auradsp_virtual）；
//   - driver：查 snd-aloop 在 PulseAudio 侧呈现的采集源、读 /proc/asound/cards
//     判断内核模块是否加载；
//   - 通用：默认 sink 查询（防「默认输出=虚拟 sink」的自反馈环）。
//
// ADR-012 定的口径：走 libpulse 的 pa_context，不 fork pactl 等外部命令。
// pa_context 是回调式异步 API；本类用 pa_mainloop 做阻塞 iterate，把它包成
// 同步门面——只在「模式切换」这种用户节奏的时刻调用（音频 isolate 的命令
// 处理里），绝不在实时泵路径上出现。每次调用开一条短命 context，用完即断。
//
// 纯函数部分（asound 卡表解析、loopback 源名匹配）无 FFI 依赖，供单测直测。
import '../../core/error_sink.dart';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../debug_log.dart';
import '../native_library_loader.dart';
import 'pulse_simple_ffi.dart';

/* ---------------- 纯逻辑（可单测） ---------------- */

/// /proc/asound/cards 内容里是否含 Loopback 声卡（snd-aloop 已加载）。
bool asoundCardsHasLoopback(String cardsContent) =>
    cardsContent.contains('Loopback');

/// PulseAudio 采集源名是否对应 snd-aloop 声卡。
/// 原生 PA 的 ALSA 源名形如 alsa_input.platform-snd_aloop.0.analog-stereo，
/// PipeWire 兼容层形如 alsa_input.pci-…Loopback…；两种命名都按关键字匹配。
bool isLoopbackSourceName(String name) {
  final n = name.toLowerCase();
  return n.contains('loopback') || n.contains('snd_aloop');
}

/// 从 PA 源名列表里挑 snd-aloop 的采集源（纯逻辑，可单测）。
///
/// 2026-11-02 实机实测（Ubuntu 24.04 + PipeWire，snd-aloop 单卡）：
/// 向 `alsa_output.platform-snd_aloop.0...` 写入正弦后，只有同名 sink 的
/// `.monitor` 源能采到信号（RMS 0.203），`alsa_input.platform-snd_aloop.0...`
/// 恒为 0。因此优先选 loopback 的 `.monitor`；仅在没有任何 monitor 时回退
/// 到其它 loopback 源（兼容原生 PA / 非标准命名）。
String? pickLoopbackSource(Iterable<String> sources) {
  String? fallback;
  for (final n in sources) {
    if (!isLoopbackSourceName(n)) continue;
    fallback ??= n;
    if (n.toLowerCase().endsWith('.monitor')) return n;
  }
  return fallback;
}

/// module-null-sink 的模块参数串（纯逻辑，可单测）。
///
/// 宽度跟随（2026-12-09）：[channels] 归一到 {2,4,6,8}；大于 2 时
/// 带 channels + channel_map（引擎序名称表，与开流侧
/// engineChannelPositions 逐位对应），让虚拟 sink 真能承接多声道
/// 输入——不带参数时服务端默认只建 2 声道，7.1 在入口即被折掉。
/// 2 声道保持历史参数串逐字不变（描述仍是无空格 token，见
/// virtualSinkDescription 的实测注记）。
String virtualSinkModuleArgs(int channels) {
  final ch = normEngineChannels(channels);
  final base = 'sink_name=${PulseContextService.virtualSinkName} '
      'sink_properties=device.description='
      '${PulseContextService.virtualSinkDescription}';
  if (ch <= 2) return base;
  return '$base channels=$ch channel_map=${engineChannelMapArg(ch)}';
}

/// info 回调 eol 判读（APP1-15）：>0 完成、<0 错误、0 继续。
/// 旧实现 eol!=0 一律当完成，服务端报错被吞成「空结果」。
int pulseEolStatus(int eol) => eol > 0 ? 1 : (eol < 0 ? -1 : 0);

/// 虚拟 sink 就绪判据（APP1-16）：模块必须加载成功（idx 非
/// 0xFFFFFFFF）、sink 存在、且实际宽度与期望一致——旧宽度残留
/// 不得冒充新宽度已建成。
bool virtualSinkReady({
  required int loadedIdx,
  required bool present,
  required int actualCh,
  required int wantCh,
}) =>
    loadedIdx != 0xFFFFFFFF && present && actualCh == wantCh;

/* ---------------- pa_context FFI ---------------- */

// pa_context_state: 0 UNCONNECTED 1 CONNECTING 2 AUTHORIZING
//                   3 SETTING_NAME 4 READY 5 FAILED 6 TERMINATED
const _paContextReady = 4;
const _paContextFailed = 5;
const _paContextTerminated = 6;
// pa_operation_state: 0 RUNNING 1 DONE 2 CANCELLED（本类以回调标志判完成）

typedef _MainloopNewNative = Pointer<Void> Function();
typedef _MainloopGetApiNative = Pointer<Void> Function(Pointer<Void>);
typedef _MainloopIterateNative = Int32 Function(Pointer<Void>, Int32,
    Pointer<Int32>);
typedef _MainloopFreeNative = Void Function(Pointer<Void>);
typedef _ContextNewNative = Pointer<Void> Function(
    Pointer<Void>, Pointer<Utf8>);
typedef _ContextConnectNative = Int32 Function(
    Pointer<Void>, Pointer<Utf8>, Uint32, Pointer<Void>);
typedef _ContextGetStateNative = Int32 Function(Pointer<Void>);
typedef _ContextSetStateCallbackNative = Void Function(
    Pointer<Void>, Pointer<NativeFunction<_StateCbNative>>, Pointer<Void>);
typedef _StateCbNative = Void Function(Pointer<Void>, Pointer<Void>);
typedef _ContextInfoListNative = Pointer<Void> Function(Pointer<Void>,
    Pointer<NativeFunction<_InfoCbNative>>, Pointer<Void>);
typedef _InfoCbNative = Void Function(
    Pointer<Void>, Pointer<Void>, Int32, Pointer<Void>);
typedef _ContextServerInfoNative = Pointer<Void> Function(
    Pointer<Void>, Pointer<NativeFunction<_ServerInfoCbNative>>, Pointer<Void>);
typedef _ServerInfoCbNative = Void Function(
    Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _ContextLoadModuleNative = Pointer<Void> Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<NativeFunction<_LoadModuleCbNative>>,
    Pointer<Void>);
typedef _LoadModuleCbNative = Void Function(
    Pointer<Void>, Uint32, Pointer<Void>);
typedef _ContextUnloadModuleNative = Pointer<Void> Function(
    Pointer<Void>,
    Uint32,
    Pointer<NativeFunction<_SuccessCbNative>>,
    Pointer<Void>);
typedef _SuccessCbNative = Void Function(
    Pointer<Void>, Int32, Pointer<Void>);
typedef _ContextGetModuleInfoListNative = Pointer<Void> Function(
    Pointer<Void>,
    Pointer<NativeFunction<_InfoCbNative>>,
    Pointer<Void>);
typedef _OperationGetStateNative = Int32 Function(Pointer<Void>);
typedef _OperationUnrefNative = Void Function(Pointer<Void>);
typedef _OperationCancelNative = Void Function(Pointer<Void>);
typedef _ContextDisconnectNative = Void Function(Pointer<Void>);
typedef _ContextUnrefNative = Void Function(Pointer<Void>);
typedef _StrerrorNative = Pointer<Utf8> Function(Int32);
typedef _ContextErrnoNative = Int32 Function(Pointer<Void>);

class _PulseMainLib {
  _PulseMainLib._(this._lib);

  final DynamicLibrary _lib;

  late final mainloopNew =
      _lib.lookupFunction<_MainloopNewNative, Pointer<Void> Function()>(
          'pa_mainloop_new');
  late final mainloopGetApi = _lib.lookupFunction<_MainloopGetApiNative,
      Pointer<Void> Function(Pointer<Void>)>('pa_mainloop_get_api');
  late final mainloopIterate = _lib.lookupFunction<_MainloopIterateNative,
      int Function(Pointer<Void>, int, Pointer<Int32>)>('pa_mainloop_iterate');
  late final mainloopFree =
      _lib.lookupFunction<_MainloopFreeNative, void Function(Pointer<Void>)>(
          'pa_mainloop_free');
  late final contextNew = _lib.lookupFunction<_ContextNewNative,
      Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>)>('pa_context_new');
  late final contextConnect = _lib.lookupFunction<_ContextConnectNative,
      int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Void>)>(
      'pa_context_connect');
  late final contextGetState =
      _lib.lookupFunction<_ContextGetStateNative, int Function(Pointer<Void>)>(
          'pa_context_get_state');
  late final contextSetStateCallback = _lib.lookupFunction<
      _ContextSetStateCallbackNative,
      void Function(Pointer<Void>,
          Pointer<NativeFunction<_StateCbNative>>, Pointer<Void>)>(
      'pa_context_set_state_callback');
  late final contextGetSinkInfoList = _lib.lookupFunction<
      _ContextInfoListNative,
      Pointer<Void> Function(Pointer<Void>,
          Pointer<NativeFunction<_InfoCbNative>>, Pointer<Void>)>(
      'pa_context_get_sink_info_list');
  late final contextGetSourceInfoList = _lib.lookupFunction<
      _ContextInfoListNative,
      Pointer<Void> Function(Pointer<Void>,
          Pointer<NativeFunction<_InfoCbNative>>, Pointer<Void>)>(
      'pa_context_get_source_info_list');
  late final contextGetServerInfo = _lib.lookupFunction<
      _ContextServerInfoNative,
      Pointer<Void> Function(Pointer<Void>,
          Pointer<NativeFunction<_ServerInfoCbNative>>, Pointer<Void>)>(
      'pa_context_get_server_info');
  late final contextLoadModule = _lib.lookupFunction<_ContextLoadModuleNative,
      Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>,
          Pointer<NativeFunction<_LoadModuleCbNative>>, Pointer<Void>)>(
      'pa_context_load_module');
  late final contextUnloadModule = _lib.lookupFunction<_ContextUnloadModuleNative,
      Pointer<Void> Function(Pointer<Void>, int,
          Pointer<NativeFunction<_SuccessCbNative>>, Pointer<Void>)>(
      'pa_context_unload_module');
  late final contextGetModuleInfoList = _lib.lookupFunction<
      _ContextGetModuleInfoListNative,
      Pointer<Void> Function(Pointer<Void>,
          Pointer<NativeFunction<_InfoCbNative>>, Pointer<Void>)>(
      'pa_context_get_module_info_list');
  late final operationGetState = _lib.lookupFunction<
      _OperationGetStateNative, int Function(Pointer<Void>)>(
      'pa_operation_get_state');
  late final operationUnref =
      _lib.lookupFunction<_OperationUnrefNative, void Function(Pointer<Void>)>(
          'pa_operation_unref');
  late final operationCancel = _lib.lookupFunction<_OperationCancelNative,
      void Function(Pointer<Void>)>('pa_operation_cancel');
  late final contextDisconnect = _lib.lookupFunction<_ContextDisconnectNative,
      void Function(Pointer<Void>)>('pa_context_disconnect');
  late final contextUnref =
      _lib.lookupFunction<_ContextUnrefNative, void Function(Pointer<Void>)>(
          'pa_context_unref');
  late final contextErrno =
      _lib.lookupFunction<_ContextErrnoNative, int Function(Pointer<Void>)>(
          'pa_context_errno');
  late final strerror =
      _lib.lookupFunction<_StrerrorNative, Pointer<Utf8> Function(int)>(
          'pa_strerror');

  static _PulseMainLib load() {
    return _PulseMainLib._(NativeLibraryLoader.openFirst(
        const ['libpulse.so.0', 'libpulse.so'],
        what: 'libpulse'));
  }

  String errorText(int code) {
    try {
      return strerror(code).toDartString();
    } catch (e, st) {
      swallow(e, st);
      return 'pa error $code';
    }
  }
}

/// 一次 context 会话：连接、跑若干 operation、断开。同步阻塞，带总时限。
class _Session {
  _Session(this.lib);

  final _PulseMainLib lib;
  Pointer<Void> _mainloop = nullptr;
  Pointer<Void> _context = nullptr;
  final _stateCell = malloc<Int32>()..value = 0;
  late final NativeCallable<_StateCbNative> _stateCb =
      NativeCallable<_StateCbNative>.isolateLocal(_onState);

  void _onState(Pointer<Void> ctx, Pointer<Void> userdata) {
    _stateCell.value = lib.contextGetState(ctx);
  }

  void open({Duration timeout = const Duration(seconds: 5)}) {
    try {
      _mainloop = lib.mainloopNew();
      if (_mainloop == nullptr) throw StateError('pa_mainloop_new failed');
      final api = lib.mainloopGetApi(_mainloop);
      final name = 'AuraDSP'.toNativeUtf8();
      try {
        _context = lib.contextNew(api, name);
      } finally {
        malloc.free(name);
      }
      if (_context == nullptr) throw StateError('pa_context_new failed');
      lib.contextSetStateCallback(_context, _stateCb.nativeFunction, nullptr);
      if (lib.contextConnect(_context, nullptr, 0, nullptr) < 0) {
        throw StateError(
            'pa_context_connect failed: ${lib.errorText(lib.contextErrno(_context))}');
      }
      final deadline = DateTime.now().add(timeout);
      while (true) {
        final st = _stateCell.value;
        if (st == _paContextReady) return;
        if (st == _paContextFailed || st == _paContextTerminated) {
          throw StateError(
              'pa_context not ready (state=$st): ${lib.errorText(lib.contextErrno(_context))}');
        }
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('pa_context connect timeout');
        }
        lib.mainloopIterate(_mainloop, 1, nullptr);
      }
    } catch (e) {
      // 打开失败时调用方拿不到本对象（级联构造），必须自清理已建的
      // 原生资源再外抛，否则每次失败泄漏一条 mainloop/context（审查 F1）。
      close();
      rethrow;
    }
  }

  bool _poisoned = false;

  /// 跑一个异步 operation 直到完成/失败。[status] 返回 0=未完、
  /// 1=完成、负=回调报错（eol<0）。
  ///
  /// APP1-15：超时/取消后必须先 cancel 并排空回调再返回——调用方
  /// finally 立即关 NativeCallable 并 free doneCell，旧实现只
  /// unref 不等回调，后续 iterate/disconnect 投递旧回调即写已
  /// 释放内存。排空仍不落定则毒化会话：后续 operation 直接抛，
  /// close 只 disconnect 不再 iterate，回调永不投递。
  void runOperation(Pointer<Void> op, int Function() status,
      {Duration timeout = const Duration(seconds: 5)}) {
    if (op == nullptr) {
      throw StateError(
          'pa operation rejected: ${lib.errorText(lib.contextErrno(_context))}');
    }
    if (_poisoned) {
      lib.operationCancel(op);
      lib.operationUnref(op);
      throw StateError('pa session poisoned by earlier operation timeout');
    }
    final deadline = DateTime.now().add(timeout);
    try {
      while (status() == 0) {
        if (lib.operationGetState(op) != 0 /* RUNNING */) break;
        if (DateTime.now().isAfter(deadline)) {
          lib.operationCancel(op);
          // 排空：继续 iterate 直到 operation 落定或回调到达，
          // 上界 2s；落定前绝不返回（回调资源在调用方手里）。
          final drainDeadline =
              DateTime.now().add(const Duration(seconds: 2));
          while (status() == 0 &&
              lib.operationGetState(op) == 0 &&
              DateTime.now().isBefore(drainDeadline)) {
            lib.mainloopIterate(_mainloop, 1, nullptr);
          }
          if (status() == 0 && lib.operationGetState(op) == 0) {
            _poisoned = true;
          }
          throw StateError('pa operation timeout');
        }
        lib.mainloopIterate(_mainloop, 1, nullptr);
      }
      if (status() < 0) {
        throw StateError(
            'pa operation error: ${lib.errorText(lib.contextErrno(_context))}');
      }
      if (status() == 0) {
        // operation 已落定但完成回调未到（被取消）：不许当成功。
        throw StateError('pa operation cancelled before completion');
      }
    } finally {
      lib.operationUnref(op);
    }
  }

  Pointer<Void> get context => _context;

  bool _closed = false;

  /// 幂等关闭（open 失败自清理与调用方 finally 可能各调一次，重复释放
  /// 原生对象会崩溃，故以 _closed 守卫，审查 F1）。
  void close() {
    if (_closed) return;
    _closed = true;
    if (_context != nullptr) {
      lib.contextDisconnect(_context);
      lib.contextUnref(_context);
      _context = nullptr;
    }
    if (_mainloop != nullptr) {
      lib.mainloopFree(_mainloop);
      _mainloop = nullptr;
    }
    _stateCb.close();
    malloc.free(_stateCell);
  }
}

/* ---------------- 服务 ---------------- */

class PulseContextService {
  static const String virtualSinkName = 'auradsp_virtual';
  // 描述只能是无空格 token：PA 模块参数解析器对 sink_properties 内层
  // 引号的转义口径与直觉相反——带引号的 "AuraDSP Virtual" 被服务端以
  // invalid index 拒绝，裸 token 通过（2026-11-01 pa_context 探针实测）。
  static const String virtualSinkDescription = 'AuraDSP-Virtual';
  static String get virtualMonitorName => '$virtualSinkName.monitor';

  _PulseMainLib? _libField;
  _PulseMainLib get _lib => _libField ??= _PulseMainLib.load();

  /// 在既有会话里收集 sink/source 名列表（info 结构首字段即 name）。
  List<String> _collectNames(_Session session, {required bool sinks}) {
    final names = <String>[];
    final doneCell = malloc<Int32>()..value = 0;
    final cb = NativeCallable<_InfoCbNative>.isolateLocal(
        (Pointer<Void> ctx, Pointer<Void> info, int eol, Pointer<Void> ud) {
      if (eol != 0) {
        doneCell.value = pulseEolStatus(eol);
        return;
      }
      if (info != nullptr) {
        // try/catch（安全审查 2026-11-02）：设备名来自音频服务器，
        // 本机任何进程都能注册带任意字节名的 sink/source，非法
        // UTF-8 会让 toDartString 抛异常——逸出 NativeCallable
        // 回调即成为音频 isolate 的未捕获错误。坏条目跳过即可
        // （同 server-info 回调的既有口径）。
        try {
          final namePtr = info.cast<Pointer<Utf8>>().value;
          if (namePtr != nullptr) names.add(namePtr.toDartString());
        } catch (e, st) {
          swallow(e, st);
        }
      }
    });
    try {
      final op = sinks
          ? _lib.contextGetSinkInfoList(
              session.context, cb.nativeFunction, nullptr)
          : _lib.contextGetSourceInfoList(
              session.context, cb.nativeFunction, nullptr);
      session.runOperation(op, () => doneCell.value);
    } finally {
      cb.close();
      malloc.free(doneCell);
    }
    return names;
  }

  /// 在既有会话里收集「sink 名 → 声道数」。声道数取自 pa_sink_info 的
  /// sample_spec.channels 与 channel_map.channels 的较大者：PipeWire 兼容
  /// 层下 sample_spec 常报节点协商值、channel_map 报真实布局宽度，两者在
  /// 多声道配置里并不总是相等；取大者才不漏报（宁可上界宽，也不把 7.1
  /// 误判成 2.0——真机正是这样把文件按立体声折掉）。
  ///
  /// pa_sink_info 布局（pulse/introspect.h，64 位）：name/proplist/description
  /// 三个指针在前（0/8/16），随后 sample_spec(4B format + 4B rate + 1B ch
  /// + 3B pad = 12B @24)，channel_map(1B ch + 1B pad + NUL 名串)紧随其后。
  /// 只用「name 偏移/尺寸」做定位，其余按固定偏移读取；读失败回落 2。
  Map<String, int> _collectSinkChannels(_Session session) {
    final result = <String, int>{};
    final doneCell = malloc<Int32>()..value = 0;
    final ptrSize = sizeOf<Pointer<Void>>();
    // name 在 0；sample_spec 起点 = 3 个指针之后（结构体 8B 对齐）
    final specOffset = ptrSize == 8 ? 24 : 12;
    final sampleChOffset = specOffset + 8; // format(4)+rate(4)
    final mapChOffset = sampleChOffset + 4; // spec 12B 含 3B pad
    final cb = NativeCallable<_InfoCbNative>.isolateLocal(
        (Pointer<Void> ctx, Pointer<Void> info, int eol, Pointer<Void> ud) {
      if (eol != 0) {
        doneCell.value = pulseEolStatus(eol);
        return;
      }
      if (info == nullptr) return;
      try {
        final base = info.cast<Uint8>();
        final namePtr = base.cast<Pointer<Utf8>>().value;
        if (namePtr == nullptr) return;
        final name = namePtr.toDartString();
        final sampleCh = (base + sampleChOffset).cast<Uint8>().value;
        final mapCh = (base + mapChOffset).cast<Uint8>().value;
        final ch = sampleCh > mapCh ? sampleCh : mapCh;
        // 只认 {2,4,6,8}（引擎 channels.count 合法集）；其余（如 1/3/5）
        // 归一到不大于它的最大值，保证下游钳制器拿到合法上界。
        result[name] = ch >= 8
            ? 8
            : ch >= 6
                ? 6
                : ch >= 4
                    ? 4
                    : 2;
      } catch (e, st) {
        swallow(e, st);
      }
    });
    try {
      final op = _lib.contextGetSinkInfoList(
          session.context, cb.nativeFunction, nullptr);
      session.runOperation(op, () => doneCell.value);
    } finally {
      cb.close();
      malloc.free(doneCell);
    }
    return result;
  }

  /// 默认 sink 的实际声道数（2/4/6/8）；探测失败或非 Linux 环境回落 2。
  /// 与 [probeNames] 同口径「一次会话取齐」：设置页与初始化各调一次，
  /// 多开会话在 PA 异常时会成倍放超时。
  /// 指定 sink 的实际声道数（APP1-73：显式选定 sink 只查它
  /// 本人；虚拟 sink 本人/未知返回 null，不作能力）。
  int? sinkChannelsFor(String name) {
    if (name.isEmpty || name == virtualSinkName) return null;
    final session = _Session(_lib)..open();
    try {
      return _collectSinkChannels(session)[name];
    } finally {
      session.close();
    }
  }

  int defaultSinkChannels() {
    final session = _Session(_lib)..open();
    try {
      final def = _collectDefaultSink(session);
      if (def == null) return 2;
      final map = _collectSinkChannels(session);
      return map[def] ?? 2;
    } finally {
      session.close();
    }
  }

  /// 各 sink 的人类可读描述（pa_sink_info.description，偏移 16 =
  /// 第三个指针槽：name/index/description）。供设置页输出设备
  /// 选择器展示（sink 名是 alsa_output.* 技术串、不可直接示人）。
  /// 读到的串不可解码/为空时不收录，UI 回落显示 sink 名。
  Map<String, String> _collectSinkDescriptions(_Session session) {
    final result = <String, String>{};
    final doneCell = malloc<Int32>()..value = 0;
    final ptrSize = sizeOf<Pointer<Void>>();
    final descOffset = ptrSize * 2;
    final cb = NativeCallable<_InfoCbNative>.isolateLocal(
        (Pointer<Void> ctx, Pointer<Void> info, int eol, Pointer<Void> ud) {
      if (eol != 0) {
        doneCell.value = pulseEolStatus(eol);
        return;
      }
      if (info == nullptr) return;
      try {
        final base = info.cast<Uint8>();
        final namePtr = base.cast<Pointer<Utf8>>().value;
        if (namePtr == nullptr) return;
        final name = namePtr.toDartString();
        final descPtr =
            (base + descOffset).cast<Pointer<Utf8>>().value;
        if (descPtr == nullptr) return;
        final desc = descPtr.toDartString().trim();
        if (desc.isNotEmpty) result[name] = desc;
      } catch (e, st) {
        swallow(e, st);
      }
    });
    try {
      final op = _lib.contextGetSinkInfoList(
          session.context, cb.nativeFunction, nullptr);
      session.runOperation(op, () => doneCell.value);
    } finally {
      cb.close();
      malloc.free(doneCell);
    }
    return result;
  }

  /// 一次会话内取齐「名单 + 默认 sink + 默认 sink 声道」（init 与
  /// linuxstatus 共用，避免重复探测）。sinkChannels/
  /// sinkDescriptions 为全 sink 映射（LNX-REV-02 输出选择用）。
  ({
    List<String> sinks,
    List<String> sources,
    String? defaultSink,
    int defaultSinkChannels,
    Map<String, int> sinkChannels,
    Map<String, String> sinkDescriptions,
  }) probeAll() {
    final session = _Session(_lib)..open();
    try {
      final def = _collectDefaultSink(session);
      final chans = _collectSinkChannels(session);
      return (
        sinks: _collectNames(session, sinks: true),
        sources: _collectNames(session, sinks: false),
        defaultSink: def,
        defaultSinkChannels: (def == null ? null : chans[def]) ?? 2,
        sinkChannels: chans,
        sinkDescriptions: _collectSinkDescriptions(session),
      );
    } finally {
      session.close();
    }
  }

  List<String> _listNames({required bool sinks}) {
    final session = _Session(_lib)..open();
    try {
      return _collectNames(session, sinks: sinks);
    } finally {
      session.close();
    }
  }

  List<String> sinkNames() => _listNames(sinks: true);
  List<String> sourceNames() => _listNames(sinks: false);

  /// 一次会话内同时取 sink/source 名单与默认 sink（状态查询专用：分开调
  /// virtualSinkPresent + findLoopbackSource + defaultSinkName 要各开一条
  /// 会话，服务端异常时每条都可能耗满超时，审查 F3）。
  ({List<String> sinks, List<String> sources, String? defaultSink}) probeNames() {
    final session = _Session(_lib)..open();
    try {
      return (
        sinks: _collectNames(session, sinks: true),
        sources: _collectNames(session, sinks: false),
        defaultSink: _collectDefaultSink(session),
      );
    } finally {
      session.close();
    }
  }

  bool virtualSinkPresent() => sinkNames().contains(virtualSinkName);

  /// 在既有会话里读默认 sink 名（pa_server_info 布局：4 个指针(32B) +
  /// pa_sample_spec (12B) 后，指针成员按 8B 对齐补齐到偏移 48 处为
  /// default_sink_name）。
  String? _collectDefaultSink(_Session session) {
    final doneCell = malloc<Int32>()..value = 0;
    String? result;
    final cb = NativeCallable<_ServerInfoCbNative>.isolateLocal(
        (Pointer<Void> ctx, Pointer<Void> info, Pointer<Void> ud) {
      try {
        if (info != nullptr) {
          final p = (info.cast<Uint8>() + 48).cast<Pointer<Utf8>>().value;
          if (p != nullptr) result = p.toDartString();
        }
      } catch (e, st) {
        // swallow: 结构偏移异常时静默放弃（仅用于状态展示/防环提示，不值得冒崩溃风险）。
        swallow(e, st);
      }
      doneCell.value = 1;
    });
    try {
      final op =
          _lib.contextGetServerInfo(session.context, cb.nativeFunction, nullptr);
      session.runOperation(op, () => doneCell.value);
    } finally {
      cb.close();
      malloc.free(doneCell);
    }
    return result;
  }

  /// 默认 sink 名（单开会话的便捷入口；状态查询用 [probeNames] 复用会话）。
  String? defaultSinkName() {
    final session = _Session(_lib)..open();
    try {
      return _collectDefaultSink(session);
    } finally {
      session.close();
    }
  }

  /// 确保虚拟 sink 存在：缺失则 pa_context_load_module 加载
  /// module-null-sink 并复查。返回最终是否存在。
  int? _lastLoadedVirtualModuleIdx;

  /// 当前在服虚拟 sink 的声道宽度（ensureVirtualSink 成功后记下；
  /// 卸载后归 0=未建）。宽度变化重建的判据在控制器侧，本类只记账。
  int _virtualSinkChannels = 0;
  int get virtualSinkChannels => _virtualSinkChannels;

  /// 在既有会话里收集可能属于 auradsp_virtual 的 module-null-sink 模块索引。
  List<int> _collectResidualModuleIndices(_Session session) {
    final indices = <int>[];
    final doneCell = malloc<Int32>()..value = 0;
    final ptrSize = sizeOf<Pointer<Void>>();
    final nameOffset = ptrSize == 8 ? 8 : 4;
    final argOffset = ptrSize == 8 ? 16 : 8;

    final cb = NativeCallable<_InfoCbNative>.isolateLocal(
        (Pointer<Void> ctx, Pointer<Void> info, int eol, Pointer<Void> ud) {
      if (eol != 0) {
        doneCell.value = pulseEolStatus(eol);
        return;
      }
      if (info != nullptr) {
        try {
          final idx = info.cast<Uint32>().value;
          final namePtr = (info.cast<Uint8>() + nameOffset).cast<Pointer<Utf8>>().value;
          final argPtr = (info.cast<Uint8>() + argOffset).cast<Pointer<Utf8>>().value;
          final name = namePtr != nullptr ? namePtr.toDartString() : '';
          final arg = argPtr != nullptr ? argPtr.toDartString() : '';
          if (name == 'module-null-sink' &&
              (arg.contains(virtualSinkName) || arg.contains(virtualSinkDescription))) {
            indices.add(idx);
          }
        } catch (e, st) {
          swallow(e, st);
        }
      }
    });

    try {
      final op = _lib.contextGetModuleInfoList(
          session.context, cb.nativeFunction, nullptr);
      session.runOperation(op, () => doneCell.value);
    } finally {
      cb.close();
      malloc.free(doneCell);
    }
    return indices;
  }

  /// 在既有会话里卸载指定模块索引。
  bool _unloadModule(_Session session, int idx) {
    final doneCell = malloc<Int32>()..value = 0;
    final successCell = malloc<Int32>()..value = 0;
    final cb = NativeCallable<_SuccessCbNative>.isolateLocal(
        (Pointer<Void> ctx, int success, Pointer<Void> ud) {
      successCell.value = success;
      doneCell.value = 1;
    });
    try {
      final op = _lib.contextUnloadModule(
          session.context, idx, cb.nativeFunction, nullptr);
      session.runOperation(op, () => doneCell.value);
      final ok = successCell.value != 0;
      dbgLog('PULSE unload-module idx=$idx ok=$ok');
      return ok;
    } catch (e, st) {
      swallow(e, st);
      return false;
    } finally {
      cb.close();
      malloc.free(doneCell);
      malloc.free(successCell);
    }
  }

  /// 卸载虚拟 sink 模块（DRV-01 自动卸载）：
  /// 优先卸载当前已知加载的 module index，同时扫描并清理所有残留的
  /// auradsp_virtual module-null-sink 实例。
  void unloadVirtualSink() {
    try {
      final session = _Session(_lib)..open();
      try {
        final toUnload = <int>{};
        if (_lastLoadedVirtualModuleIdx != null) {
          toUnload.add(_lastLoadedVirtualModuleIdx!);
        }
        toUnload.addAll(_collectResidualModuleIndices(session));
        var allOk = true;
        if (toUnload.isNotEmpty) {
          dbgLog('PULSE unloading virtual sink module(s): $toUnload');
          for (final idx in toUnload) {
            if (!_unloadModule(session, idx)) allOk = false;
          }
        }
        // APP1-16：卸载失败仍清索引/宽度会让后续 ensure 误判
        // 无残留；核验 sink 确实消失才清记账。
        final stillPresent =
            _collectNames(session, sinks: true).contains(virtualSinkName);
        if (allOk && !stillPresent) {
          _lastLoadedVirtualModuleIdx = null;
          _virtualSinkChannels = 0;
        } else {
          dbgLog('PULSE unload virtual sink incomplete '
              '(allOk=$allOk stillPresent=$stillPresent); keeping records');
        }
      } finally {
        session.close();
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 确保虚拟 sink 存在：
  /// DRV-01 规则：安装前如果发现有驱动残留（已有 auradsp_virtual 模块或 sink），
  /// 自动卸载后重装，确保虚拟声卡干净。
  /// [channels] = 期望宽度（归一 {2,4,6,8}）：sink 按引擎工作声道
  /// 跟随建成（2026-12-09），多声道输入不再在入口被服务端折成 2。
  bool ensureVirtualSink({int channels = 2}) {
    final wantCh = normEngineChannels(channels);
    final session = _Session(_lib)..open();
    try {
      // 1. 安装前如果发现有驱动残留，自动卸载
      final residuals = _collectResidualModuleIndices(session);
      final sinkExists =
          _collectNames(session, sinks: true).contains(virtualSinkName);
      if (residuals.isNotEmpty || sinkExists || _lastLoadedVirtualModuleIdx != null) {
        dbgLog('PULSE residual virtual sink/module detected '
            '(residuals=$residuals, sinkExists=$sinkExists, lastIdx=$_lastLoadedVirtualModuleIdx); '
            'unloading before reinstall');
        final toUnload = <int>{...residuals};
        if (_lastLoadedVirtualModuleIdx != null) {
          toUnload.add(_lastLoadedVirtualModuleIdx!);
        }
        var unloadOk = true;
        for (final idx in toUnload) {
          if (!_unloadModule(session, idx)) unloadOk = false;
        }
        _lastLoadedVirtualModuleIdx = null;
        // APP1-16：残留卸不掉时旧宽度 sink 还在，继续 load 只会
        // 撞名失败或冒充新宽度——诚实失败，等下轮重试。
        if (!unloadOk &&
            _collectNames(session, sinks: true).contains(virtualSinkName)) {
          dbgLog('PULSE residual virtual sink could not be unloaded; '
              'aborting ensure (wantCh=$wantCh)');
          _virtualSinkChannels = 0;
          return false;
        }
      }

      // 2. 加载全新 module-null-sink
      final idxCell = malloc<Uint32>()..value = 0xFFFFFFFF;
      final doneCell = malloc<Int32>()..value = 0;
      final cb = NativeCallable<_LoadModuleCbNative>.isolateLocal(
          (Pointer<Void> ctx, int idx, Pointer<Void> ud) {
        idxCell.value = idx;
        doneCell.value = 1;
      });
      var loadedIdx = 0xFFFFFFFF;
      final modName = 'module-null-sink'.toNativeUtf8();
      final modArgs = virtualSinkModuleArgs(wantCh).toNativeUtf8();
      try {
        final op = _lib.contextLoadModule(
            session.context, modName, modArgs, cb.nativeFunction, nullptr);
        session.runOperation(op, () => doneCell.value);
        loadedIdx = idxCell.value;
        dbgLog('PULSE module-null-sink load idx=$loadedIdx');
        if (loadedIdx != 0xFFFFFFFF) {
          _lastLoadedVirtualModuleIdx = loadedIdx;
        }
      } finally {
        malloc.free(modName);
        malloc.free(modArgs);
        cb.close();
        malloc.free(idxCell);
        malloc.free(doneCell);
      }

      // 3. 复查：加载成功 + sink 存在 + 实际宽度一致才算建成
      // （APP1-16，旧实现仅以名字存在定成功并记期望宽度）。
      final present =
          _collectNames(session, sinks: true).contains(virtualSinkName);
      final actualCh =
          present ? (_collectSinkChannels(session)[virtualSinkName] ?? 0) : 0;
      final ready = virtualSinkReady(
          loadedIdx: loadedIdx,
          present: present,
          actualCh: actualCh,
          wantCh: wantCh);
      _virtualSinkChannels = ready ? wantCh : 0;
      if (ready) {
        dbgLog('PULSE virtual sink ready: ch=$wantCh');
      } else {
        dbgLog('PULSE virtual sink not ready: idx=$loadedIdx '
            'present=$present actualCh=$actualCh wantCh=$wantCh');
        if (loadedIdx != 0xFFFFFFFF && present && actualCh != wantCh) {
          // 本轮建成但宽度不符：卸掉不留错宽 sink 冒充。
          if (_unloadModule(session, loadedIdx)) {
            _lastLoadedVirtualModuleIdx = null;
          }
        }
      }
      return ready;
    } catch (e, st) {
      swallow(e, st);
      return false;
    } finally {
      session.close();
    }
  }

  /// snd-aloop 采集源（PA 侧名字）；不存在返回 null。
  /// 优先同名 sink 的 `.monitor`（实测唯一能采到回环信号的源，
  /// 见 [pickLoopbackSource]）。
  String? findLoopbackSource() => pickLoopbackSource(sourceNames());

  /// snd-aloop 内核模块是否已加载（/proc/asound/cards 本地真值）。
  /// 本文件即 Linux 平台层，直接读 procfs（与 debug_log 读文件同性质）。
  bool asoundLoopbackLoaded() {
    try {
      return asoundCardsHasLoopback(File('/proc/asound/cards').readAsStringSync());
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }
}
