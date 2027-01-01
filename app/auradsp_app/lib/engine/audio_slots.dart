// part of audio_isolate.dart —— P1 按区拆分，纯搬运零改行。
part of 'audio_isolate.dart';
/// 扫描 worker 入口（独立 isolate，2026-12-09 修复4）。
///
/// 为什么整轮搬离音频 isolate：C2 的分块只在**步间**让出事件循环，而
/// 深扫每一步本身是一记同步 FFI（借宿主查一个候选的元数据，实测 p95
/// 148ms / max 165ms，坏插件可达秒级）——步进期间音频 isolate 的事件
/// 循环纹丝不动，泵随之停摆，用户听到的是持续的深扫卡顿（实测投诉）。
/// 与 ③ 的慢 FFI 离线程同策：整轮扫描（begin/step/end/getAll）在
/// worker isolate 里跑，音频 isolate 只转发进度/完成事件，泵全程不
/// 受步长影响。引擎句柄按地址传入（扫描状态在引擎侧、调用自带同步）。
void _scanWorkerMain(List<Object?> args) {
  final reply = args[0] as SendPort;
  final handle = Pointer<Void>.fromAddress(args[1] as int);
  final dir = args[2] as String;
  final deep = args[3] as bool;
  // 深扫每步 1 个（单次宿主往返可能几十到几百毫秒）；快扫每步 8 个
  // （PE 版本资源读取是纯 I/O，很快）。
  final batchSize = deep ? 1 : 8;
  try {
    final lib = AuraDspLib.load();
    var candidateTotal =
        AuraDspLib.pluginScanBeginWrap(lib, handle, dir: dir, deep: deep);
    reply.send({
      'evt': 'pluginScanProgress',
      'done': 0,
      'total': candidateTotal,
      'found': 0,
    });

    var guard = 0;
    var processed = 0;
    var aborted = false;
    while (true) {
      final stepped =
          AuraDspLib.pluginScanStepWrap(lib, handle, maxItems: batchSize);
      if (stepped <= 0) {
        // 引擎侧 0 = 扫描任务不存在/中断（含宿主进程超时被杀）。
        // 与「候选全部处理完」区分：后者 processed 已达 total。
        if (candidateTotal > 0 && processed < candidateTotal) aborted = true;
        break;
      }
      processed += stepped;
      final pr = AuraDspLib.pluginScanProgressWrap(lib, handle);
      final total = pr.total < 0 ? candidateTotal : pr.total;
      if (total > 0) candidateTotal = total;
      reply.send({
        'evt': 'pluginScanProgress',
        'done': pr.processed,
        'total': total,
        'found': lib.pluginGetCount(handle),
      });
      // 防御：候选数为 0 或引擎异常时避免死循环
      if (++guard > 20000) break;
    }

    final totalCount = AuraDspLib.pluginScanEndWrap(lib, handle);
    final allJson = AuraDspLib.pluginGetAllJson(lib, handle);
    reply.send({
      'evt': 'pluginScanned',
      'count': totalCount,
      'json': allJson,
      if (aborted) 'aborted': true,
    });
  } catch (e) {
    reply.send({'evt': 'error', 'msg': '插件扫描失败：$e'});
    // 失败也要收尾，避免扫描任务悬挂导致后续扫描被 begin 打断
    try {
      final lib = AuraDspLib.load();
      AuraDspLib.pluginScanEndWrap(lib, handle);
    } catch (e2, st) {
      swallow(e2, st);
    }
    reply.send({
      'evt': 'pluginScanned',
      'count': 0,
      'json': '[]',
      'aborted': true,
    });
  }
}

/// C2：分块扫描（异步，由 'pluginScan' 命令 fire-and-forget 启动）。
///
/// 为什么不用一次性 `pluginScan`：那是一记长阻塞 FFI——快扫 ~120ms（76 个）
/// 尚可，深扫要 LoadLibrary 每个 DLL（实测 3.6s），期间调用方完全无法
/// 让出，音频泵停摆、进度无从上报。切成小步后进度实时回传、列表边扫边长；
/// 2026-12-09 起步进整体在 worker isolate 执行（见 [_scanWorkerMain]），
/// 本函数只负责派发与转发，对外事件契约与旧路径完全同构，UI 侧无需区分。
Future<void> _scanChunked({
  required AuraDspLib lib,
  required Pointer<Void> handle,
  required String dir,
  required bool deep,
  required void Function(Map<String, dynamic>) send,
}) {
  final port = ReceivePort();
  final done = Completer<void>();
  var finished = false;
  void finish() {
    if (finished) return;
    finished = true;
    port.close();
    if (!done.isCompleted) done.complete();
  }

  port.listen((dynamic msg) {
    if (msg is Map) {
      final m = msg.cast<String, dynamic>();
      send(m);
      if (m['evt'] == 'pluginScanned') finish();
    }
  });
  Isolate.spawn(
    _scanWorkerMain,
    [port.sendPort, handle.address, dir, deep],
  ).then((_) {}, onError: (Object e) {
    // worker 起不来：按扫描失败同口径收尾（error + aborted 完成事件）。
    if (finished) return;
    send({'evt': 'error', 'msg': '插件扫描失败：$e'});
    try {
      AuraDspLib.pluginScanEndWrap(lib, handle);
    } catch (e2, st) {
      swallow(e2, st);
    }
    send({
      'evt': 'pluginScanned',
      'count': 0,
      'json': '[]',
      'aborted': true,
    });
    finish();
  });
  return done.future;
}

/// C3：异步挂载。
///
/// 旧实现在 isolate 事件循环上同步调 `pluginSlotLoadWrap`——实测挂载耗时
/// p50 77.6ms、max 1144.1ms（KV-Element-FX）。而音频泵（每 5ms 一轮推 WASAPI）
/// 与命令处理在同一事件循环上，于是 1.1s 的挂载 ≈ 跳过 220 轮泵 →
/// buffer underrun → 用户听到的就是"挂载时卡一下"。
///
/// 改为：引擎侧 `slot_load_async` 只做微秒级入队（重活挪到引擎控制线程，
/// 且不持 m_hostMutex），这里 fire-and-forget 轮询 task_state，每轮之间
/// `await Future<void>.delayed` 让出事件循环 → 音频泵照常推进。
Future<int> _slotLoadAsync(AuraDspLib lib, Pointer<Void> handle, int slot,
    String path, String id, void Function(Map<String, dynamic>) send,
    {Map<String, Object?>? trusted}) async {
  final (rc, timedOut, accepted) = await _submitAndWait(lib, handle, slot, send,
      isLoad: true, path: path, id: id, trusted: trusted);
  // 被拒（该槽已有任务在跑）：在跑的任务自己会发终态事件。这里不得再发
  // rc=0 的“失败”帧——UI 会把 pluginMirror 清成未加载（2026-10-31 审查）。
  if (!accepted) return -1; // APP1-54 被拒≠真失败，调用方不清镜像
  final statusJson = AuraDspLib.pluginSlotGetStatusJson(lib, handle, slot);
  final stage = AuraDspLib.pluginSlotGetInsertStageWrap(lib, handle, slot);
  send({
    'evt': 'pluginSlotLoaded',
    'slot': slot,
    'path': path,
    'rc': rc,
    'status': statusJson,
    'stage': stage,
    'busy': false,
    // D5：true = 等满上界仍无终态（插件挂死）。rc 已是 0（失败），
    // 这个字段让 UI 能区分"插件自己报错"与"它压根没回来"。
    if (timedOut) 'timedOut': true,
  });
  return rc;
}

/// C3：异步卸载。同 [_slotLoadAsync] 的根因——卸载重活（deactivate / destroy /
/// FreeLibrary，实测 p50 18.2ms、max 231.3ms）也必须移出事件循环。
Future<int> _slotUnloadAsync(AuraDspLib lib, Pointer<Void> handle, int slot,
    void Function(Map<String, dynamic>) send) async {
  final (rc, timedOut, accepted) = await _submitAndWait(lib, handle, slot, send,
      isLoad: false);
  if (!accepted) return 0;
  final statusJson = AuraDspLib.pluginSlotGetStatusJson(lib, handle, slot);
  send({
    'evt': 'pluginSlotUnloaded',
    'slot': slot,
    'rc': rc,
    'status': statusJson,
    'busy': false,
    if (timedOut) 'timedOut': true,
  });
  return rc;
}

/// C3 轮询节奏与上界（D5 收口）。
///
/// 每轮 5ms 与泵节奏一致——这个间隔是"让出事件循环"的最小粒度，不改。
/// 上界原为 30000 轮 = **150s**：注释自己写着「实测 p50 18.2ms / max 231.3ms」，
/// 也就是正常路径连千分之一都用不到；而真挂死时用户对着转圈的 spinner 等
/// 2.5 分钟，期间没有任何提示（既不说"在等什么"，也不说"还要多久"）。
/// 5s 已是实测 max 的 20 倍，足够覆盖"大插件冷启动 + 磁盘慢"的极端情况。
const int kSlotTaskPollMs = 5;
const int kSlotTaskMaxWaitMs = 5000;

/// C3：提交异步任务并轮询到终态。返回 `(语义码, 是否超时, 是否被接受)`。
/// 语义码：1 成功 / 0 失败（与引擎 load/unload 的返回约定一致）；第三个
/// 分量 false 表示任务根本没入队（该槽已有任务在跑）——调用方不得发终态。
///
/// 超时（D5）：不再静默返回 0——先做兜底收口，再由调用方把 `timedOut` 带给 UI。
/// 兜底为什么走**同步** unload：`submitSlotUnloadAsync` 在 `taskState == 1` 时
/// 直接返回 false（"该槽已有任务在跑"），异步路径自己救不了自己。同步 unload
/// 会就地收口，且它内部等的 RT 在途块有 quarantine 上界（B3，~100ms），不会
/// 无限阻塞。代价是这一次调用卡住本 isolate，但相比"卡 150s 且无提示"可接受。
///
/// 被拒（该槽已有任务在跑）时**不发**终态事件——那个在跑的任务自己会发，
/// 这里静默返回避免误报"失败"。
Future<(int, bool, bool)> _submitAndWait(AuraDspLib lib, Pointer<Void> handle, int slot,
    void Function(Map<String, dynamic>) send,
    {required bool isLoad, String path = '', String id = '',
    Map<String, Object?>? trusted}) async {
  final accepted = isLoad
      ? (trusted != null
          ? AuraDspLib.pluginSlotLoadAsyncTrustedWrap(
              lib, handle, slot, path, id: id, trusted: trusted)
          : AuraDspLib.pluginSlotLoadAsyncWrap(lib, handle, slot, path, id: id))
      : AuraDspLib.pluginSlotUnloadAsyncWrap(lib, handle, slot);
  if (accepted == 0) return (0, false, false);

  send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': true});
  final sw = Stopwatch()..start();
  try {
    // 按墙钟而非轮数收口：Future.delayed(5ms) 的实际调度粒度受事件循环负载
    // 影响，轮数 × 5ms 只是名义值（D2 在 C++ 侧踩过同一个坑：Sleep(1) 的
    // 实际粒度 5-15ms，3000 次循环名义 3s、实测 15-45s）。
    while (sw.elapsedMilliseconds < kSlotTaskMaxWaitMs) {
      final st = AuraDspLib.pluginSlotTaskStateWrap(lib, handle, slot);
      if (st != 1) return (st == 2 ? 1 : 0, false, true);
      // 关键：让出事件循环，音频泵才能在这 5ms 内推进。
      await Future<void>.delayed(const Duration(milliseconds: kSlotTaskPollMs));
    }
    _forceUnloadStuckSlot(lib, handle, slot);
  } finally {
    send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': false});
  }
  return (0, true, true);
}

/// D5 超时兜底：该槽的异步任务卡在 RUNNING，异步 unload 会被
/// 「taskState==1」拒掉，只能同步强制收口。兜底本身失败也不能盖掉
/// "超时"这个事实（调用方已经拿到 timedOut=true 并会上报 rc=0）。
void _forceUnloadStuckSlot(AuraDspLib lib, Pointer<Void> handle, int slot) {
  // APP1-67：同步 unload 会无上界等 lifecycle mutex——在音频
  // isolate 执行时插件挂死即泵停摆、timedOut 事件都发不出。
  // 改 worker isolate 执行（句柄按地址传入，同扫描 worker 口径），
  // 本 isolate 立即返回发终态；worker 卡死也只卡它自己。
  final addr = handle.address;
  unawaited(
    Isolate.run(() {
      final wlib = AuraDspLib.load();
      AuraDspLib.pluginSlotUnloadWrap(
          wlib, Pointer<Void>.fromAddress(addr), slot);
    }).catchError((Object e) {
      dbgLog('[audio_slots] D5 超时兜底 unload 失败 slot=$slot: $e');
    }),
  );
}
