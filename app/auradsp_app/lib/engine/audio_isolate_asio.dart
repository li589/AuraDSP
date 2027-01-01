// audio_isolate_asio.dart — ASIO 模式重构 S4：虚拟 ASIO 跨进程双线
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'apo_win32.dart';
import 'debug_log.dart';

part 'audio_isolate_asio_string_slots.g.dart';
// audio_isolate_asio.dart — ASIO 模式重构 S4：虚拟 ASIO 跨进程双线
//
// 契约单一真相：core/desktop/windows-drivers/04_asio_driver/
// AsioDriverShared.h。
//   参数块 Local\AuraDSP_AsioDriverParams：本 isolate 是唯一写
//   者——虚拟形态（asioFlavor=virtual）下把 paramMirror 序列化为
//   引擎 ApplyParamsString 同格式的参数串写入，驱动泵按 seq 变
//   化应用到 DAW 进程内的引擎实例（此前该引擎恒跑默认参数）。
//   App 不再自开自家驱动会话（去假会话，方案 D1）。
//   遥测块 Local\AuraDSP_AsioDriverTelemetry：驱动写、本
//   isolate 读——100ms 轮询，把 DAW 在场/已处理帧/汇状态转成
//   asiostatus 事件、把峰值/频谱合成与本地引擎同形状的 viz
//   事件（UI 消费管线零改动，镜像 APO 通道先例）。
//
// 平台口径与 APO 通道一致：两类对象无条件构造、惰性激活；非
// Windows 时 kernel32 加载失败即永久静默；任何 FFI 失败都吞掉
// 并只记一条日志，绝不波及音频路径。

const String _asioParamsName = r'Local\AuraDSP_AsioDriverParams';
// 命名空间（2026-12-02 定罪修正）：两块原用 Global\ 前缀，但 Global
// 对象只许服务/管理员令牌创建——参数块由本 App 创建、遥测块由 DAW
// 内的驱动创建，两边都是普通用户令牌，真实会话里恒失败（日志连环
// 实证 cannot create param block）。App 与 DAW 同处交互会话，
// Local\ 即足；APO 因 audiodg 在 session 0 才必须 Global\，不迁。
// 契约真相仍以 AsioDriverShared.h 为准，本处名字必须逐字一致。
const String _asioTelemetryName = r'Local\AuraDSP_AsioDriverTelemetry';
const int _asioParamsMagic = 0x50444141; // 'AADP'
// v3（2026-12-24，ENG-14）：参数块新增 6 个定长字符串槽，承载
// eq.curve / arbmag.string / liveprog.code / liveprogmc.code /
// convolver.ir.path / ddc.load；payload 仍放 graph.order / comp.bandpack /
// 数值参数。v4（2026-12-27，RV27-B-05）：字符串槽扩到引擎上限
// （arbmag/liveprog/liveprogmc 各 256KiB，其余 4KiB），参数块扩到 1MiB，
// 消除超限静默截断。v5（2027-01-01，W-08）：liveprog/liveprogmc 槽随
// 引擎上限扩到 1MiB，参数块扩到 4MiB。v2 奇偶 seqlock 协议不变；
// 旧 App/驱动版本全等拒绝，安全降级为默认参数。
const int _asioParamsVersion = 5;
const int _asioParamsBytes = 4194304;
const int _asioParamsPayloadOffset = 64;
const int _asioParamsPayloadCap = 8127;
const int _asioParamsStringsOffset = 8192;
// 字符串槽表由 tools/gen/gen_asio_string_params.py 生成到
// audio_isolate_asio_string_slots.g.dart（part），与 AsioDriverShared.h
// 同源。

/// 载荷上限（字节）。公开只为宿主侧单测测量长度（APP1-64）。
int get asioParamsPayloadCap => _asioParamsPayloadCap;

/// 字符串槽契约（与 AsioDriverShared.h / smoke_asio_string_params.py 对齐）。
List<String> get asioStrSlotIds => _asioStrSlotIds;
List<int> get asioStrSlotCaps => _asioStrSlotCaps;
List<int> get asioStrSlotOffsets => _asioStrSlotOffsets;
int get asioParamsStringsOffset => _asioParamsStringsOffset;

const int _asioTelemetryMagic = 0x54444141; // 'AADT'
const int _asioTelemetryBytes = 4096;
// 参数块读者是同用户的 DAW 进程：IU（交互用户）口径——App 与
// DAW 都以同一交互用户运行，IU 足够且必要；WD（Everyone）会让
// 任意本地进程/用户都能向 DAW 侧引擎注入参数串（N1 在 APO 块
// 上已关掉的同类面，2026-11-23 审查补齐到 ASIO 两块）。不需
// APO 的 LPAC 穿透描述符（读者不是 AppContainer）。
const String _asioSharedSddl = 'D:(A;;GA;;;IU)(A;;GA;;;OW)';

/// 参数块载荷序列化。effectiveChannels 只覆盖 channels.count 的发送值，
/// 不修改镜像中的用户原值；能力恢复后可由 isolate 重新派发。
///
/// graph.order 排在最前（APP1-64）：它记的是链里有哪些模块、什么顺序，
/// 丢不得；装不下时丢的是载荷尾部（packAsioParamPayload），排最后就恒
/// 第一个被丢——DAW 侧继续跑旧链且无提示。驱动逐项解析、不分先后
/// （AuraAsioEngineLoader.h 的 ApplyParamsString），位置对读者无差别。
/// 任意文本字符串（eq.curve / arbmag.string / liveprog.code /
/// liveprogmc.code / convolver.ir.path / ddc.load）不走本载荷，走块尾
/// 定长字符串槽（`_packStringSlots` / `packAsioStringSlot`）。
String serializeAsioParamPayload(
  Map<String, ({bool isFloat, double value})> mirror,
  Map<String, String>? strMirror, {
  int? effectiveChannels,
}) {
  final parts = <String>[];
  final order = strMirror?['graph.order'];
  if (order != null &&
      order.isNotEmpty &&
      !order.contains(';') &&
      !order.contains('=')) {
    parts.add('graph.order=$order');
  }
  final mbEnabled = (mirror['comp.mb_enable']?.value ?? 0) != 0;
  if (mbEnabled) {
    parts.add('comp.bandpack=${_compBandPack(mirror)}');
  }
  final ids = mirror.keys.toList()..sort();
  for (final id in ids) {
    final e = mirror[id]!;
    // P2：56 个 band 键改用单条 comp.bandpack 紧凑通道；APO/UI 仍走标准
    // 参数。MB 关闭时连 pack 一起省略，避免把图/会话尾部挤出 cap。
    if (id.startsWith('comp.band') || id == 'comp.bandpack') {
      continue;
    }
    if (!e.value.isFinite) continue;
    final value = id == 'channels.count' && effectiveChannels != null
        ? effectiveChannels.toDouble()
        : e.value;
    if (e.isFloat) {
      parts.add('$id=$value');
    } else {
      parts.add('$id=${value.toInt()}');
    }
  }
  return parts.join(';');
}

String _compBandPack(Map<String, ({bool isFloat, double value})> mirror) {
  const keys = ['threshold', 'ratio', 'knee', 'attack', 'release', 'enable', 'solo', 'mute'];
  const defaults = [-18.0, 4.0, 0.0, 0.14, 0.14, 1.0, 0.0, 0.0];
  final out = <String>[];
  for (var b = 1; b <= 7; b++) {
    for (var k = 0; k < 8; k++) {
      final e = mirror['comp.band$b.${keys[k]}'];
      // APP-37（2026-12-21）：非有限值落回默认——NaN.toInt() 会抛，Infinity
      // 会被格式化成 "Infinity" 写进参数块被驱动当坏参数。上方逐键循环对
      // 其它参数已有同口径的跳过，这里此前漏了。
      final v = e != null && e.value.isFinite ? e.value : defaults[k];
      if (k == 5 || k == 6 || k == 7) {
        out.add(v.toInt().toString());
      } else {
        out.add(v.toStringAsFixed(4));
      }
    }
  }
  return out.join(',');
}

/// 载荷装进参数块的结果（APP1-64）：bytes 是真正写进块的字节，dropped
/// 是因此没发出去的参数 id（按载荷原序）。装得下时 dropped 为空。
typedef AsioPayloadPack = ({Uint8List bytes, List<String> dropped});

/// 把载荷装进参数块：装得下原样返回；装不下在 cap 内最后一个 ';' 处
/// 截断，保每条参数完整（驱动按 ';' 切分，半条会被当成坏参数）。
AsioPayloadPack packAsioParamPayload(String payload, int cap) {
  final bytes = utf8.encode(payload);
  if (bytes.length <= cap) return (bytes: bytes, dropped: const []);
  var end = cap;
  while (end > 0 && bytes[end] != 0x3B) {
    end--;
  }
  // 截断点不含那个 ';'：留下的完整条数 = 留下的 ';' 数 + 1（end 归零
  // 时一条都留不下）。
  var kept = end > 0 ? 1 : 0;
  for (var i = 0; i < end; i++) {
    if (bytes[i] == 0x3B) kept++;
  }
  final dropped = <String>[];
  var index = 0;
  for (final part in payload.split(';')) {
    if (index++ >= kept) dropped.add(part.split('=').first);
  }
  return (bytes: bytes.sublist(0, end), dropped: dropped);
}

/// 把一条字符串参数装进定长槽：UTF-8 编码，超 cap-1 时在 UTF-8 字符
/// 边界截断，末尾补 NUL。返回的 bytes 含 NUL，length 不含 NUL。
({Uint8List bytes, int length}) packAsioStringSlot(String text, int cap) {
  var encoded = utf8.encode(text);
  if (encoded.length > cap - 1) {
    var end = cap - 1;
    while (end > 0 && (encoded[end] & 0xC0) == 0x80) {
      end--;
    }
    encoded = encoded.sublist(0, end);
  }
  final out = Uint8List(encoded.length + 1);
  out.setRange(0, encoded.length, encoded);
  out[encoded.length] = 0;
  return (bytes: out, length: encoded.length);
}

/// 超限段（APP1-64）。镜像每变一次就落一次块，超限期间每次都截断——
/// 逐次记日志会刷屏，逐次报界面更是。一段超限从首次截断到再次装得下：
/// 段首报界面一次；被丢的集合有变化时返回变化供记日志，没变返回 null。
class AsioTruncationRun {
  List<String> _dropped = const [];

  /// [dropped] 为空表示这次装得下了（段尾）。
  ({bool started, List<String> dropped})? note(List<String> dropped) {
    if (_same(dropped, _dropped)) return null;
    final started = dropped.isNotEmpty && _dropped.isEmpty;
    _dropped = dropped;
    return (started: started, dropped: dropped);
  }

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// 参数块发布者（虚拟形态激活；Client 形态下恒空操作）。
class AsioParamPublisher {
  Map<String, ({bool isFloat, double value})>? _mirror;
  Map<String, String>? _strMirror;
  bool Function()? _bypassOf;
  bool Function()? _muteOf;
  void Function(int dropped)? _truncatedOf;
  final _truncation = AsioTruncationRun();

  /// 虚拟形态控制模式开关（isolate 的 asiomode 分支维护）。
  bool active = false;

  Pointer<Void>? _mapping;
  Pointer<Uint8>? _view;
  Pointer<Uint32>? _u32;
  Pointer<Int32>? _i32;
  bool _permFail = false;
  int _failCount = 0;
  int _retryAfterMs = 0;
  int _seq = 0;
  int _requestSeq = 0;
  int? _effectiveChannels;
  Timer? _debounce;

  void bind({
    required Map<String, ({bool isFloat, double value})> mirror,
    required Map<String, String> strMirror,
    required bool Function() bypassOf,
    required bool Function() muteOf,
    void Function(int dropped)? truncatedOf,
  }) {
    _mirror = mirror;
    _strMirror = strMirror;
    _bypassOf = bypassOf;
    _muteOf = muteOf;
    _truncatedOf = truncatedOf;
  }

  Pointer<Void> _createMapping(ApoWin32 w, Pointer<Utf16> name) {
    final sddl = _asioSharedSddl.toNativeUtf16();
    final pSd = calloc<Pointer<Void>>();
    final pSize = calloc<Uint32>();
    Pointer<Void>? sd;
    try {
      if (w.convertSddl(sddl, 1, pSd, pSize) == 0) return nullptr;
      sd = pSd.value;
      final sa = calloc<ApoSecurityAttributes>();
      sa.ref.nLength = sizeOf<ApoSecurityAttributes>();
      sa.ref.lpSecurityDescriptor = sd;
      sa.ref.bInheritHandle = 0;
      try {
        return w.createFileMappingW(nullptr, sa.cast(), apoPageReadWrite,
            0, _asioParamsBytes, name);
      } finally {
        calloc.free(sa);
      }
    } finally {
      calloc.free(sddl);
      calloc.free(pSd);
      calloc.free(pSize);
      if (sd != null) w.localFree(sd);
    }
  }

  /// 创建/映射失败记账（2026-12-02）：旧实现首败即置 _permFail 永久
  /// 放弃——Global\ 时代每次进模式首败即终身静默，是「连不上 DAW」
  /// 的放大器。改为退避重试（1s 起、5s 封顶），只记首败日志防刷屏；
  /// _permFail 只留给 FFI/平台不可用（下方 catch 分支，非 Windows 等）。
  void _noteCreateFailure(String message) {
    _failCount++;
    final delay = _failCount >= 5 ? 5000 : _failCount * 1000;
    _retryAfterMs = DateTime.now().millisecondsSinceEpoch + delay;
    if (_failCount == 1) dbgLog(message);
  }

  bool _ensure() {
    if (_view != null) return true;
    if (_permFail) return false;
    if (DateTime.now().millisecondsSinceEpoch < _retryAfterMs) return false;
    try {
      final w = apoWin32();
      final name = _asioParamsName.toNativeUtf16();
      Pointer<Void> handle;
      try {
        handle = w.openFileMappingW(apoFileMapAllAccess, 0, name);
        if (handle.address == 0) handle = _createMapping(w, name);
      } finally {
        calloc.free(name);
      }
      if (handle.address == 0) {
        _noteCreateFailure('asio publisher: cannot create param block');
        return false;
      }
      final view = w.mapViewOfFile(
          handle, apoFileMapAllAccess, 0, 0, _asioParamsBytes);
      if (view.address == 0) {
        _noteCreateFailure('asio publisher: map view failed');
        return false;
      }
      _failCount = 0;
      _retryAfterMs = 0;
      _mapping = handle;
      _view = view.cast();
      _u32 = view.cast();
      _i32 = view.cast();
      if (_u32![0] != _asioParamsMagic ||
          _u32![1] != _asioParamsVersion) {
        // 全新块（零填充）或旧版块：重写块头，seq 自 0 起，下方
        // flushAll 以镜像真值全量铺载荷。
        _u32![0] = _asioParamsMagic;
        _u32![1] = _asioParamsVersion;
        _seq = 0;
        _i32![2] = 0;
        _u32![4] = 0;
        _i32![6] = 0; // W7：端点序号（reserved1[0]）随块头重置归零
        _u32![8] = 0; // 字符串槽有效位图（flushAll 会重写）
        for (var s = 0; s < _asioStrSlotCount; s++) {
          _u32![9 + s] = 0;
        }
      } else {
        _seq = _i32![2];
      }
      dbgLog('asio publisher: param block mapped '
          '(seq=$_seq, handle=0x${_mapping!.address.toRadixString(16)})');
      flushAll();
      return true;
    } catch (e) {
      _permFail = true;
      dbgLog('asio publisher unavailable: $e');
      return false;
    }
  }

  /// 镜像序列化：引擎 ApplyParamsString 同格式 "id=value;..."。
  /// channels.count 自 W6（2026-11-24）起**随镜像下发**：驱动不再把它
  /// 钉成 DAW 协商宽，App 的 4.0/2.0 档位因此能真正改变 DAW 进程内
  /// 引擎的处理宽度（流宽与引擎宽不一致由驱动 chmap 适配层承担）。
  /// 任意文本字符串（脚本/曲线/文件路径）走块尾定长槽，见
  /// `_packStringSlots`；payload 只保留 graph.order / comp.bandpack /
  /// 数值参数。
  String _serialize() {
    final mirror = _mirror;
    if (mirror == null) return '';
    return serializeAsioParamPayload(
      mirror,
      _strMirror,
      effectiveChannels: _effectiveChannels,
    );
  }

  /// 字符串槽打包（在 seqlock 写窗口外完成编码/截断，窗口内只做拷贝）。
  /// 镜像中不存在的 id 不置有效位，驱动保持引擎默认值；镜像中为空串
  /// 的 id 置有效位且长度 0，驱动按空串下发（卸载/清空语义）。
  ({List<Uint8List> slots, List<int> lengths, int mask}) _packStringSlots() {
    final slots = List<Uint8List>.filled(_asioStrSlotCount, Uint8List(0));
    final lengths = List<int>.filled(_asioStrSlotCount, 0);
    var mask = 0;
    final strMirror = _strMirror;
    if (strMirror == null) {
      return (slots: slots, lengths: lengths, mask: mask);
    }
    for (var s = 0; s < _asioStrSlotCount; s++) {
      final text = strMirror[_asioStrSlotIds[s]];
      if (text == null) continue;
      final packed = packAsioStringSlot(text, _asioStrSlotCaps[s]);
      slots[s] = packed.bytes;
      lengths[s] = packed.length;
      mask |= 1 << s;
    }
    return (slots: slots, lengths: lengths, mask: mask);
  }

  /// 全量落块（v2 奇偶 seqlock 协议，v4 块含扩容字符串槽，与 APO 参数块同协议）：
  /// seq 先置奇数（写入中）→ 写载荷/字节数/bypass/mute → 再置偶数
  /// （稳定）。读者前后各取一次 seq，两次相同且为偶数才采信，写者
  /// 中途改写必被识破。旧"写毕才递增"让读者可在写者未进入写入态时
  /// 开始拷贝，正是撕裂窗口的来源。
  void flushAll() {
    if (!active) return;
    if (!_ensure()) return;
    final pack = packAsioParamPayload(_serialize(), _asioParamsPayloadCap);
    final bytes = pack.bytes;
    final strPack = _packStringSlots();
    // 截断不再无声（APP1-64）：被丢的参数点名进日志，每段超限向界面报
    // 一次（truncatedOf，isolate 转成事件给状态层）。此前只有一行不点名
    // 的日志，状态层无感知。
    final change = _truncation.note(pack.dropped);
    if (change != null) {
      if (change.dropped.isEmpty) {
        dbgLog('asio publisher: payload fits again');
      } else {
        dbgLog('asio publisher: payload truncated to ${bytes.length} bytes; '
            'not sent (${change.dropped.length}): ${change.dropped.join(',')}');
        if (change.started) _truncatedOf?.call(change.dropped.length);
      }
    }
    final view = _view!;
    // 1) 进入写入态：seq 变奇（(x+1)|1 保证奇数，含上次中断的奇值）。
    _seq = (_seq + 1) | 1;
    _i32![2] = _seq;
    // 2) 写载荷与独立字段（读者看到奇数不会采信）。
    for (var i = 0; i < bytes.length; i++) {
      view[_asioParamsPayloadOffset + i] = bytes[i];
    }
    view[_asioParamsPayloadOffset + bytes.length] = 0;
    _u32![4] = bytes.length;
    _i32![3] = (_bypassOf?.call() ?? false) ? 1 : 0;
    _i32![5] = (_muteOf?.call() ?? false) ? 1 : 0;
    // reserved1[1]（u32[7]，offset 28）：声道档位请求代号。驱动只在
    // init() 捕获，必须与 payload 同处奇偶 seqlock 写入窗口。
    _u32![7] = _requestSeq;
    // 字符串槽（v4）：槽内容 + 长度 + 有效位图全部在奇数窗口内写完。
    for (var s = 0; s < _asioStrSlotCount; s++) {
      final off = _asioStrSlotOffsets[s];
      final data = strPack.slots[s];
      if (data.isEmpty) {
        view[off] = 0;
      } else {
        for (var i = 0; i < data.length; i++) {
          view[off + i] = data[i];
        }
      }
    }
    _u32![8] = strPack.mask;
    for (var s = 0; s < _asioStrSlotCount; s++) {
      _u32![9 + s] = strPack.lengths[s];
    }
    // 3) 离开写入态：seq 变偶（稳定发布）。
    _seq += 1;
    _i32![2] = _seq;
  }

  /// 输出端点切换通知（W7）：参数块 reserved1[0] 递增，驱动泵在块
  /// 边界读到新序号即重开 WASAPI 汇（Open 内读注册表新端点），
  /// 不必重开 DAW。只在虚拟形态有意义；未激活/映射失败时静默。
  void bumpEndpointSeq() {
    if (!active) return;
    if (!_ensure()) return;
    final next = ((_i32![6] & 0x7FFFFFFF) + 1) & 0x7FFFFFFF;
    _i32![6] = next;
    dbgLog('asio publisher: endpoint seq -> $next');
  }

  /// 声道档位请求代号：先保存（未激活时也保留），激活后经 flushAll
  /// 与 payload 一起在奇偶 seqlock 内发布。Client 形态不激活发布者。
  void setRequestSeq(int requestSeq) {
    _requestSeq = requestSeq & 0xFFFFFFFF;
    if (!active) return;
    flushAll();
  }

  /// 记录能力钳制后的生效声道数并触发落块；用户原值仍只存在于镜像。
  void setEffectiveChannels(int channels) {
    _effectiveChannels = channels;
    noteChanged();
  }

  /// 参数镜像变更通知（setParam/setParamStr/bypass 派发点调用）：
  /// 30ms 防抖合并拖动期的高频变更，非激活时空操作。
  void noteChanged() {
    if (!active) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 30), flushAll);
  }
}

/// v1..v5 遥测的一次一致性快照。身份、token、running、dawCh 与引擎
/// 几何在拷贝前后必须完全一致；版本或 updateSeq 变化时整轮放弃。
class AsioTelemetrySnapshot {
  const AsioTelemetrySnapshot({
    required this.version,
    required this.writerPid,
    required this.requestSeq,
    required this.running,
    required this.heartbeat,
    required this.sampleRate,
    required this.dawCh,
    required this.engineCh,
    required this.engineMode,
    required this.engineReady,
    required this.bufferSize,
    required this.frames,
    required this.peakIn,
    required this.peakOut,
    required this.sinkBits,
    required this.sinkRate,
    required this.sinkConfigured,
    required this.sinkEndpoint,
  });

  final int version;
  final int writerPid;
  final int? requestSeq;
  final bool running;
  final int heartbeat;
  final int sampleRate;
  final int dawCh;
  final int? engineCh;
  final int? engineMode;
  final bool? engineReady;
  final int bufferSize;
  final int frames;
  final double peakIn;
  final double peakOut;
  final int sinkBits;
  final int sinkRate;
  final bool sinkConfigured;
  final String sinkEndpoint;

  static AsioTelemetrySnapshot? tryRead({
    required int Function(int index) readU32,
    required int Function(int index) readI32,
    required double Function(int index) readF32,
    required String Function() readEndpointId,
  }) {
    final magic = readU32(0);
    final version = readU32(1);
    if (magic != _asioTelemetryMagic || version < 1 || version > 5) {
      return null;
    }
    final writerPid = readU32(2);
    final requestSeq = version >= 4 ? readU32(146) : null;
    final engineCh = version >= 5 ? readU32(147) : null;
    final engineMode = version >= 5 ? readU32(148) : null;
    final engineReady = version >= 5 ? readU32(149) != 0 : null;
    final running = readI32(3) == 1;
    final heartbeat = readI32(4);
    final sampleRate = readU32(5);
    final dawCh = readU32(6);
    final bufferSize = readU32(7);
    final frames = (readU32(8) + readU32(9) * 4294967296.0).round();
    final peakIn = readF32(10);
    final peakOut = readF32(11);
    final updateSeq = readU32(12);
    final sinkBits = readU32(16);
    final sinkRate = readU32(14);
    final sinkConfigured = readU32(17) != 0;
    final sinkEndpoint = readEndpointId();

    final magicAfter = readU32(0);
    final versionAfter = readU32(1);
    final writerPidAfter = readU32(2);
    final requestSeqAfter = versionAfter >= 4 ? readU32(146) : null;
    final engineChAfter = versionAfter >= 5 ? readU32(147) : null;
    final engineModeAfter = versionAfter >= 5 ? readU32(148) : null;
    final engineReadyAfter =
        versionAfter >= 5 ? readU32(149) != 0 : null;
    final runningAfter = readI32(3) == 1;
    final heartbeatAfter = readI32(4);
    final dawChAfter = readU32(6);
    final updateSeqAfter = readU32(12);
    if (magicAfter != magic ||
        versionAfter != version ||
        writerPidAfter != writerPid ||
        requestSeqAfter != requestSeq ||
        engineChAfter != engineCh ||
        engineModeAfter != engineMode ||
        engineReadyAfter != engineReady ||
        runningAfter != running ||
        heartbeatAfter != heartbeat ||
        dawChAfter != dawCh ||
        updateSeqAfter != updateSeq) {
      return null;
    }
    return AsioTelemetrySnapshot(
      version: version,
      writerPid: writerPid,
      requestSeq: requestSeq,
      running: running,
      heartbeat: heartbeat,
      sampleRate: sampleRate,
      dawCh: dawCh,
      engineCh: engineCh,
      engineMode: engineMode,
      engineReady: engineReady,
      bufferSize: bufferSize,
      frames: frames,
      peakIn: peakIn,
      peakOut: peakOut,
      sinkBits: sinkBits,
      sinkRate: sinkRate,
      sinkConfigured: sinkConfigured,
      sinkEndpoint: sinkEndpoint,
    );
  }
}

/// 遥测块读者（虚拟形态激活）：asiostatus + viz 合成。
class AsioTelemetryReader {
  Pointer<Void>? _mapping;
  Pointer<Uint8>? _view;
  Pointer<Uint32>? _u32;
  Pointer<Int32>? _i32;
  Pointer<Float>? _f32;
  Pointer<Uint16>? _u16;
  Timer? _timer;
  void Function(Map<String, dynamic>)? _send;
  bool _permFail = false;
  bool _absentSent = false;
  int _lastHeartbeat = -1;
  int _staleTicks = 0;
  bool _wasLive = false;
  int _lastChCount = 2;

  void start(void Function(Map<String, dynamic>) send) {
    _send = send;
    if (_permFail) return;
    _timer ??= Timer.periodic(const Duration(milliseconds: 100), _tick);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _close();
    _wasLive = false;
    _absentSent = false;
    _lastHeartbeat = -1;
    _staleTicks = 0;
    _lastChCount = 2;
  }

  void _close() {
    try {
      if (_view != null) apoWin32().unmapViewOfFile(_view!.cast());
      if (_mapping != null) apoWin32().closeHandle(_mapping!);
    } catch (e) {
      dbgLog('asio telemetry close: $e');
    }
    _view = null;
    _mapping = null;
  }

  bool _ensure() {
    if (_view != null) return true;
    if (_permFail) return false;
    try {
      final w = apoWin32();
      final name = _asioTelemetryName.toNativeUtf16();
      Pointer<Void> handle;
      try {
        handle = w.openFileMappingW(apoFileMapRead, 0, name);
      } finally {
        calloc.free(name);
      }
      if (handle.address == 0) return false; // DAW 未起：块缺席，下 tick 重试
      final view =
          w.mapViewOfFile(handle, apoFileMapRead, 0, 0, _asioTelemetryBytes);
      if (view.address == 0) {
        _permFail = true;
        dbgLog('asio telemetry: map view failed');
        return false;
      }
      _mapping = handle;
      _view = view.cast();
      _u32 = view.cast();
      _i32 = view.cast();
      _f32 = view.cast();
      _u16 = view.cast();
      return true;
    } catch (e) {
      _permFail = true;
      dbgLog('asio telemetry unavailable: $e');
      return false;
    }
  }

  static double _peakDb(double lin) {
    if (lin <= 0.000001) return -90.0;
    final db = 20 * math.log(lin) / math.ln10;
    return db < -90.0 ? -90.0 : (db > 6.0 ? 6.0 : db);
  }

  String _readEndpointId() {
    final u16 = _u16!;
    final codes = <int>[];
    for (var i = 0; i < 96; i++) {
      final c = u16[36 + i];
      if (c == 0) break;
      codes.add(c);
    }
    return String.fromCharCodes(codes);
  }

  void _sendAbsent() {
    if (_absentSent) return;
    _absentSent = true;
    _send?.call({
      'evt': 'asiostatus',
      'running': false,
      'dawSeen': 0,
      'dawActive': 0,
    });
  }

  void _sendStaleZeroViz() {
    _send?.call({
      'evt': 'viz',
      'backend': 'asio',
      'spectrum': List<double>.filled(32, 0.0),
      'eqIn': List<double>.filled(32, 0.0),
      'l': -90.0,
      'r': -90.0,
      'stageL': List<double>.filled(32, -90.0),
      'stageR': List<double>.filled(32, -90.0),
      'chCount': _lastChCount,
      'chLevels': List<double>.filled(_lastChCount, -90.0),
      'stageCh': List<double>.filled(64, -90.0),
      'ts': DateTime.now().millisecondsSinceEpoch,
      'seq': -2,
    });
  }

  void _tick(Timer _) {
    final send = _send;
    if (send == null) return;
    if (!_ensure()) {
      _sendAbsent();
      return;
    }
    final u32 = _u32!;
    final snapshot = AsioTelemetrySnapshot.tryRead(
      readU32: (index) => u32[index],
      readI32: (index) => _i32![index],
      readF32: (index) => _f32![index],
      readEndpointId: _readEndpointId,
    );
    if (snapshot == null) {
      // 未知版本、无效块或读取期间身份/几何变化：整轮放弃，绝不发布
      // 旧 running/dawCh 与新 token 的混合快照。
      _sendAbsent();
      return;
    }
    _absentSent = false;
    final running = snapshot.running;
    final heartbeat = snapshot.heartbeat;
    if (running && heartbeat != _lastHeartbeat) {
      _lastHeartbeat = heartbeat;
      _staleTicks = 0;
    } else {
      _staleTicks++;
    }
    // 心跳停滞 1.5s（15 tick）判 DAW 已离场（块在但泵已停）。
    final live = running && _staleTicks <= 15;
    send({
      'evt': 'asiostatus',
      'version': snapshot.version,
      'writerPid': snapshot.writerPid,
      'running': live,
      // 原始 running 用于 token 的 stopped→started epoch；心跳过期只
      // 表示读者判活失败，不能伪造一次驱动停止。
      'driverRunning': snapshot.running,
      'driver': 'AuraDSP Driver',
      'dawSeen': 1,
      'dawActive': live ? 1 : 0,
      'dawFrames': snapshot.frames,
      'dawPeakIn': snapshot.peakIn,
      'dawPeakOut': snapshot.peakOut,
      'dawSr': snapshot.sampleRate,
      'dawCh': snapshot.dawCh,
      // v4 尾段 u32[146]（offset 584）。旧版本不得解析/转发 token。
      if (snapshot.version >= 4) 'requestSeq': snapshot.requestSeq,
      if (snapshot.version >= 5) 'engineCh': snapshot.engineCh,
      if (snapshot.version >= 5) 'engineMode': snapshot.engineMode,
      if (snapshot.version >= 5) 'engineReady': snapshot.engineReady,
      'dawSinkBits': snapshot.sinkBits,
      'dawSinkRate': snapshot.sinkRate,
      'dawSinkConfigured': snapshot.sinkConfigured,
      'dawSinkEndpoint': snapshot.sinkEndpoint,
    });
    if (live) {
      _wasLive = true;
      final outDb = _peakDb(snapshot.peakOut);
      // v3（r65）：逐声道峰值在块尾（f32 索引 130 起为入、138 起
      // 为出）。v5 起驱动另报引擎侧活动宽度 engineChannels：峰值按
      // 引擎声道序紧凑排列，必须按它取数（4 宽引擎取前 4 位 = FL/FR/
      // BL/BR；旧口径按流宽 dawCh 取前 4 位会把 C/LFE 显示成 BL/BR）。
      // v2 及以下回落立体声合成（peakOut 折叠单值左右同格）。
      final engineCh = snapshot.engineCh;
      final chSource = (engineCh != null &&
              engineCh >= 2 &&
              engineCh <= 8)
          ? engineCh
          : snapshot.dawCh;
      var chCount = 2;
      var chLevels = <double>[outDb, outDb];
      if (snapshot.version >= 3 && chSource >= 2 && chSource <= 8) {
        chCount = chSource;
        chLevels = List<double>.generate(
            chSource, (c) => _peakDb(_f32![138 + c]));
        _lastChCount = chCount;
      }
      // W8（2026-11-24）：主页两柱在 `cc<=2` 分支取 l/r，而旧口径
      // 两者都填折叠单值 peakOut —— 矩阵 2.0 下 L/R 物理独立、显示
      // 却恒同亮（user 实测）。v3 有逐声道峰值时以 chLevels[0]/[1]
      // 为准，与本地泵与桥路径的 levelLDbfs/levelRDbfs 同语义；
      // v2 块没有逐声道数据，才回落单值。
      final levelL = chLevels.isNotEmpty ? chLevels[0] : outDb;
      final levelR = chLevels.length > 1 ? chLevels[1] : outDb;
      send({
        'evt': 'viz',
        'backend': 'asio',
        'spectrum': snapshot.version >= 2
            ? List<double>.generate(32, (i) => _f32![66 + i])
            : List<double>.filled(32, 0.0),
        'eqIn': snapshot.version >= 2
            ? List<double>.generate(32, (i) => _f32![98 + i])
            : List<double>.filled(32, 0.0),
        'l': levelL,
        'r': levelR,
        'stageL': List<double>.filled(32, -90.0),
        'stageR': List<double>.filled(32, -90.0),
        'chCount': chCount,
        'chLevels': chLevels,
        'stageCh': List<double>.filled(64, -90.0),
        'ts': DateTime.now().millisecondsSinceEpoch,
        'seq': heartbeat,
      });
    } else if (_wasLive) {
      _wasLive = false;
      _sendStaleZeroViz();
    }
  }
}
