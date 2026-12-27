// compile_tracker.dart — 脚本编译在途状态机（立体声 / 多声道各一实例）。
//
// 背景（2026-12-27）：脚本页此前用「引擎运行状态 lpStatus + 5 秒兜底定时器」
// 推断一次编译是否完成。引擎状态是全局量——新代码还在 worker 里编译时，
// 它回报的仍是上一份代码的状态，于是大脚本一点编译就瞬间显示「编译成功」；
// 5 秒兜底又把「编译中」清掉；worker 10 秒超时的回执随后到达时，顶部仍
// 是成功、右下仍是就绪。
//
// 一次编译是否完成只能由这次请求自己的回执决定：
//   - submit()   ：setLiveprogCode 下发时登记（前台编译），pending = true；
//   - onResult() ：paramResult 到达时销账，且只有「最新一次前台提交」的
//                  回执才落 outcome / tookMs；
//   - settle()   ：没有回执通道的传输（Android Root HAL 读回状态）收口；
//   - markLost() ：回执确定拿不到了（看门狗到期 / 音频 isolate 重启）。
//                  结果未知按「未载入」处理：outcomeOk = false、outcomeLost
//                  置位，绝不留 null——页面拿 null 会退回「看引擎全局状态」，
//                  而那时引擎跑的是上一份代码，状态 1 会被当成这次成功。
//
// 回执分两类（以 reqSeq 是否为空区分）：
//   - 前台编译（用户点编译 / 载入脚本）：带提交序号，参与在途计数；
//   - 后台热重载（拖滑块联动改码，35ms 节流，不带序号）：不算「正在编译」
//     （否则拖滑块时状态条每帧闪烁），结果只在没有前台编译在途时才落账。
//
// 纯 Dart、无 Flutter 依赖，便于单测。
class LiveprogCompileTracker {
  int _seq = 0;
  int _outstanding = 0;

  /// 最新一次前台提交的序号（随回执原样回传，用于认领结果）。
  int get seq => _seq;

  /// 是否仍有已下发、尚未回执的前台编译（含被 1A 队列顶替但未回执的）。
  bool get pending => _outstanding > 0;

  /// 最新认领到的编译结果；null = 尚无回执（或从未提交）。
  bool? outcomeOk;

  /// 最新结果是否为「回执丢失，按未载入处理」（非引擎判定，须与语法错误、
  /// worker 超时区分呈现）。
  bool outcomeLost = false;

  /// 最新回执是否为 worker 超时放弃（与普通语法错误区分呈现）。
  bool outcomeTimedOut = false;

  /// 最新回执的引擎侧编译耗时（ms），-1 = 未知。
  int tookMs = -1;

  /// 登记一次前台下发，返回随命令带上的序号。
  int submit() {
    _seq++;
    _outstanding++;
    tookMs = -1;
    outcomeLost = false;
    outcomeTimedOut = false;
    return _seq;
  }

  /// 收到一条回执。
  ///
  /// [seq] 是回执回传的提交序号：非空 = 前台编译，null = 后台热重载。
  /// [superseded] 表示它对应被顶替、根本没有编译的请求。
  void onResult({
    int? seq,
    required bool superseded,
    required bool ok,
    required int tookMs,
    bool timedOut = false,
  }) {
    if (seq == null) {
      // 后台热重载的回执：用户编译在途时结果归它自己，不抢先落账。
      if (_outstanding > 0) return;
      _apply(ok, tookMs, timedOut);
      return;
    }
    if (_outstanding > 0) _outstanding--;
    if (superseded) return;
    // 仍在途的更早一次前台编译：结果属于它，不是最新一次的。
    if (seq != _seq) return;
    _apply(ok, tookMs, timedOut);
  }

  void _apply(bool ok, int tookMs, bool timedOut) {
    outcomeOk = ok;
    outcomeLost = false;
    outcomeTimedOut = timedOut;
    this.tookMs = tookMs;
  }

  /// 没有逐请求回执的传输：以读回的引擎状态为准，只解除在途。
  void settle() => _outstanding = 0;

  /// 回执确定拿不到：解除在途并记「未载入」（结果未知不得当成功）。
  ///
  /// 看门狗到期传 [timedOut] = true（与 worker 超时同文案）；音频 isolate
  /// 重启走默认值（中断）。回执若此后仍迟到且序号仍是最新一次的，照常落账。
  void markLost({bool timedOut = false}) {
    _outstanding = 0;
    outcomeOk = false;
    outcomeLost = true;
    outcomeTimedOut = timedOut;
    tookMs = -1;
  }

  /// 卸载 / 重置：在途与结果全部清空。
  void reset() {
    _outstanding = 0;
    outcomeOk = null;
    outcomeLost = false;
    outcomeTimedOut = false;
    tookMs = -1;
  }
}
