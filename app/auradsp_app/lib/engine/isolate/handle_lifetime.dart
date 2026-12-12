// handle_lifetime.dart — 引擎句柄生命周期门（APP1-01/02）。
//
// 问题：扫描 worker / 预检 / 编辑器 / 预设等离线程任务只拿到句柄
// 裸地址；shutdown 后泵收尾 destroy 与 worker 步进竞态即
// use-after-free。pluginSlotLoad 预检 await 期间 unload/shutdown
// 可先行，probe 返回后仍以捕获句柄继续加载（命令全序被破坏）。
//
// 本门提供三件事：
//  1. 扫描单飞（同一句柄同时只允许一轮扫描）；
//  2. 槽代际（unload/新 load/关闭作废旧代际，await 后复验）；
//  3. 在途登记（destroy 前 waitDrained；超时宁可漏句柄不 UAF）。
import 'dart:async';

class HandleLifetime {
  bool _closing = false;
  bool _scanActive = false;
  int _inFlight = 0;
  final Map<int, int> _slotGen = {};
  Completer<void>? _drained;

  bool get closing => _closing;
  int get inFlight => _inFlight;

  /// 扫描单飞获取；关闭中或已有扫描在跑返回 false。
  bool tryAcquireScan() {
    if (_closing || _scanActive) return false;
    _scanActive = true;
    return true;
  }

  void releaseScan() => _scanActive = false;

  int slotGeneration(int slot) => _slotGen[slot] ?? 0;

  /// 新 load 开始：推进代际并返回本轮代际（旧 load 的 await
  /// 复验随即失效）。
  int beginSlotLoad(int slot) {
    final gen = slotGeneration(slot) + 1;
    _slotGen[slot] = gen;
    return gen;
  }

  /// unload 等使在途 load 失效。
  void invalidateSlot(int slot) => beginSlotLoad(slot);

  bool slotCurrent(int slot, int gen) =>
      !_closing && slotGeneration(slot) == gen;

  /// 进入关闭：此后一切新任务拒绝、全部槽代际失效。
  void beginClosing() => _closing = true;

  /// 登记一个持句柄的在途任务；完成/异常都释放计数。
  Future<T> track<T>(Future<T> Function() op) async {
    _inFlight++;
    try {
      return await op();
    } finally {
      _inFlight--;
      if (_inFlight == 0) {
        _drained?.complete();
        _drained = null;
      }
    }
  }

  /// 等在途任务排空；超时返回 false（调用方应跳过 destroy，
  /// 漏一个句柄远好于 use-after-free）。
  Future<bool> waitDrained(Duration timeout) async {
    if (_inFlight == 0) return true;
    _drained ??= Completer<void>();
    try {
      await _drained!.future.timeout(timeout);
      return _inFlight == 0;
    } on TimeoutException {
      return false;
    }
  }
}
