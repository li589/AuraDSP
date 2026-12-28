/*
 * debug_trace.dart — 调试追踪总线（UI 动作 → 引擎接收 → 回执）
 *
 * 目标：所有调试打印/控件动作都汇总到同一条结构化事件流，默认关闭；
 * 命令行 `--debug` / `--debug-log=<path>` 打开。发布构建零开销（所有入口
 * 先判 enabled 再格式化）。
 *
 * 事件类别：
 *   ui     用户点击/拖动（控件类型、参数 id、值）
 *   param  发往音频 isolate 的参数命令（setParam/setParamStr）
 *   engine 引擎回执 paramResult（已接收值、rc、耗时、拒绝原因）
 *   command 非参数命令（bypass/getParams/音频模式/播放等）
 *   lifecycle/debug  启动、会话、异常
 *
 * 输出：JSONL（默认 %TEMP%\auradsp_debug_trace.jsonl），每行一个事件；
 * 200ms 批量落盘，避免拖动滑块时 60Hz 同步 IO 阻塞 UI。
 * 音频 isolate 不直接调用本类（其 RT 约束更严）；它已有的 paramResult
 * 事件由主 isolate 的 state_events 统一记录。
 */
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/widgets.dart';

import '../../engine/debug_log.dart';

class DebugEvent {
  DebugEvent(this.seq, this.ts, this.cat, this.action, this.data);

  final int seq;
  final String ts;
  final String cat;
  final String action;
  final Map<String, Object?>? data;

  /// 单行摘要。
  ///
  /// engine 回执里的 `rc` 是往返结果而不是被设置的值，必须写成 `rc=0`；
  /// 旧写法把它当 value 打印（`eq.enable = 0`），看起来像参数被设成了 0。
  String get oneLine {
    final id = data?['id'];
    final suffix = id == null ? '' : ' $id';
    if (cat == 'engine') {
      final rc = data?['rc'];
      final value = data?['value'];
      final tookMs = data?['tookMs'];
      final msg = data?['msg'];
      // val= 是音频 isolate 回显的“已接收值”，与 [param] send 的 = 值对照；
      // 耗时写成 took=…ms，避免被误读成回传的数值。
      final v = value == null ? '' : ' val=$value';
      final ms = (tookMs is int && tookMs >= 0) ? ' took=${tookMs}ms' : '';
      final m = (msg is String && msg.isNotEmpty) ? ' · $msg' : '';
      return '#$seq [$cat] $action$suffix$v rc=$rc$ms$m';
    }
    final value = data?['value'] ?? data?['cmd'];
    final v = value == null ? '' : ' = $value';
    return '#$seq [$cat] $action$suffix$v';
  }
}

class DebugTrace {
  DebugTrace._();

  static final DebugTrace instance = DebugTrace._();

  final ValueNotifier<bool> _enabledNotifier = ValueNotifier<bool>(false);

  /// 调试流是否开启。HUD 通过 [enabledListenable] 订阅运行时开关，
  /// 不再依赖 MaterialApp 外观重建（设置页切换后立即挂载/卸下）。
  bool get enabled => _enabledNotifier.value;
  set enabled(bool value) {
    if (_enabledNotifier.value == value) return;
    _enabledNotifier.value = value;
  }

  ValueListenable<bool> get enabledListenable => _enabledNotifier;

  bool console = false;
  String logPath = '';

  /// 屏幕物理像素（宽, 高）。由 main 侧注入——core 层不直接依赖
  /// window_manager，保持调试总线可在纯逻辑测试里独立使用。
  /// null 表示未知（测试环境 / 无窗口管理器）：此时不写 screen 字段。
  (int, int)? screenPhysical;

  final List<DebugEvent> _last = <DebugEvent>[];
  final Set<String> _controls = <String>{};
  final Set<String> _acked = <String>{};

  /// 本会话实际产生过 control.hit 的可录控件（覆盖率的分子）。
  final Set<String> _hitSeen = <String>{};

  final StringBuffer _pending = StringBuffer();
  RandomAccessFile? _file;
  int _bytesWritten = 0;
  Timer? _flushTimer;
  int _seq = 0;
  String _session = '';
  bool _initialized = false;
  bool _flushWarned = false;

  List<DebugEvent> get lastEvents => List<DebugEvent>.unmodifiable(_last);
  int get controlCount => _controls.length;
  int get ackCount => _acked.length;

  /// 已被点过的可录控件数；与 [controlCount] 之比即录制覆盖率。
  int get hitCount => _hitSeen.length;
  Set<String> get controls => Set<String>.unmodifiable(_controls);

  /// 命令行入口；无 --debug 时完全不产生文件/定时器。
  void initFromArgs(List<String> args) {
    if (_initialized) return;
    _initialized = true;
    var want = args.contains('--debug');
    var path = '';
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      if (a == '--debug-log' && i + 1 < args.length) {
        path = args[i + 1];
        want = true;
      } else if (a.startsWith('--debug-log=')) {
        path = a.substring('--debug-log='.length);
        want = true;
      } else if (a == '--debug-console') {
        console = true;
      }
    }
    if (!want) return;
    enabled = true;
    logPath = path.isNotEmpty
        ? path
        : '${Directory.systemTemp.path}${Platform.pathSeparator}auradsp_debug_trace.jsonl';
    _session = DateTime.now().toIso8601String();
    try {
      final f = File(logPath);
      f.parent.createSync(recursive: true);
      // 打开前先轮转（2026-11-08 审计·调试低4）：与 dbgLog 共用
      // rotateLogFileIfOversized 口径，此前本文件只追加无上限。
      // 轮转失败不许拖垮整个 trace 打开流程：单独兜住并报告。
      try {
        rotateLogFileIfOversized(logPath, kLogRotateCapBytes);
      } catch (e) {
        debugPrint('[DebugTrace] rotate on open failed: $e');
      }
      _bytesWritten = 0;
      _file = f.openSync(mode: FileMode.append);
      _flushTimer = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => flush(),
      );
      event(
        'debug',
        'session.start',
        data: {'session': _session, 'pid': pid, 'args': args, 'log': logPath},
      );
      debugPrint('[DebugTrace] enabled -> $logPath');
    } catch (e) {
      enabled = false;
      debugPrint('[DebugTrace] open failed: $e');
    }
  }

  /// 运行时开关（第四十四轮 S4，设置页「调试模式」）：开 =
  /// 与 initFromArgs 相同的打开流程（默认临时路径）；关 =
  /// 刷盘、关文件、停定时器。命令行已开时关只停文件面，
  /// enabled 一并置假（HUD 随之卸下——开关即真相）。
  void setEnabledRuntime(bool on) {
    if (on) {
      if (enabled) return;
      enabled = true;
      _initialized = true;
      logPath =
          '${Directory.systemTemp.path}${Platform.pathSeparator}auradsp_debug_trace.jsonl';
      _session = DateTime.now().toIso8601String();
      try {
        final f = File(logPath);
        f.parent.createSync(recursive: true);
        try {
          rotateLogFileIfOversized(logPath, kLogRotateCapBytes);
        } catch (e) {
          debugPrint('[DebugTrace] rotate on open failed: $e');
        }
        _bytesWritten = 0;
        _file = f.openSync(mode: FileMode.append);
        _flushTimer = Timer.periodic(
          const Duration(milliseconds: 200),
          (_) => flush(),
        );
        event(
          'debug',
          'session.start',
          data: {
            'session': _session,
            'pid': pid,
            'args': const ['<runtime-toggle>'],
            'log': logPath,
          },
        );
        debugPrint('[DebugTrace] enabled (runtime) -> $logPath');
      } catch (e) {
        enabled = false;
        debugPrint('[DebugTrace] open failed: $e');
      }
    } else {
      if (!enabled) return;
      event('debug', 'session.end', data: const {'via': 'runtime-toggle'});
      _flushTimer?.cancel();
      _flushTimer = null;
      flush();
      try {
        _file?.closeSync();
      } catch (e) {
        debugPrint('[DebugTrace] close failed: $e');
      }
      _file = null;
      _bytesWritten = 0;
      enabled = false;
      debugPrint('[DebugTrace] disabled (runtime)');
    }
  }

  /// 测试用：只打开文件与内存态，**不启动 200ms 周期落盘定时器**。
  ///
  /// 为什么需要单独入口：`initFromArgs` 会装一个 periodic Timer，而 widget
  /// 测试跑在 fake_async 里，测试结束时该定时器仍「pending」，框架直接判
  /// 失败（pending timers 断言）。几何/字段契约的测试不需要定时器——它们
  /// 显式调 flush 收尾。
  @visibleForTesting
  void openForTesting(String path) {
    resetForTesting();
    enabled = true;
    logPath = path;
    _session = DateTime.now().toIso8601String();
    final f = File(path);
    f.parent.createSync(recursive: true);
    _file = f.openSync(mode: FileMode.append);
    _bytesWritten = 0;
  }

  /// 测试用：重置单例状态，避免多个用例互相污染。
  @visibleForTesting
  void resetForTesting() {
    _flushTimer?.cancel();
    _flushTimer = null;
    flush();
    try {
      _file?.closeSync();
    } catch (e) {
      // 关闭失败不阻塞退出；调试总线自身不能反过来抛错。
      debugPrint('[DebugTrace] close failed: $e');
    }
    _file = null;
    _bytesWritten = 0;
    enabled = false;
    console = false;
    logPath = '';
    _pending.clear();
    _last.clear();
    _controls.clear();
    _acked.clear();
    _hitSeen.clear();
    _seq = 0;
    _initialized = false;
  }

  void event(String cat, String action, {Map<String, Object?>? data}) {
    if (!enabled) return;
    final ts = DateTime.now().toIso8601String();
    final e = DebugEvent(++_seq, ts, cat, action, _sanitize(data));
    _last.add(e);
    if (_last.length > 48) _last.removeAt(0);
    try {
      final row = <String, Object?>{
        'ts': ts,
        'seq': e.seq,
        'session': _session,
        'cat': cat,
        'action': action,
        if (e.data != null) 'data': e.data,
      };
      final line = jsonEncode(row, toEncodable: (o) => o.toString());
      _pending.write(line);
      _pending.write('\n');
      if (console) stdout.writeln(line);
    } catch (err) {
      // 事件序列化失败不能反过来影响业务；只记一条最小行。
      _pending.write(
        '{"ts":"$ts","seq":${e.seq},"cat":"debug","action":"encode_error","data":"$err"}\n',
      );
    }
  }

  /// 可录控件登记：首次出现记一条 register，是录制覆盖率的分母。
  ///
  /// **登记 id 必须与该控件 [controlHit] 上报的 id 逐字相同**（单通道约定，
  /// 2026-12-13 owner 裁定「只留一套、不要冗余」）。覆盖率 = 命中 ∩ 登记 /
  /// 登记，两边同口径才可算。此前这里还登记参数绑定控件的裸引擎 id（如
  /// `reverb.wet`），而命中用的是 `param.reverb.wet`：裸 id 永远等不到命中，
  /// 特效页点遍也到不了 90%，HUD 的计数还被同一控件重复贡献两次。
  ///
  /// 在控件**构建期**登记：带 `ValueKey<String>` 的基础控件由
  /// `registerBaseControl` 统一处理，自己上报的控件各自在 build 里调。这样
  /// 没被点到的控件也进得了分母——只在命中时才登记的话，覆盖率对这类控件
  /// 恒为 100%，等于没测。[controlHit] 里那次登记只是兜底。
  ///
  /// 参数绑定控件的引擎参数 id 不走这里：由 [controlHit] 的 `param` 参数写进
  /// `control.hit`，供 UI→DSP 链路核对（tools/probes/debug/summarize_trace.py）
  /// 按引擎 id 与 `param.send` / `engine.ack` 对账。
  void registerControl(String id, {String kind = 'param'}) {
    if (!enabled || id.isEmpty || _controls.contains(id)) return;
    _controls.add(id);
    event('ui', 'control.register', data: {'id': id, 'kind': kind});
  }

  /// 没接 key 的控件的兜底上报：只有类别与可读 label，没有稳定 id、没有几何，
  /// 不能回放，也不进覆盖率。
  ///
  /// 接了 key 的控件只发 [controlHit]，不再发 tap——一次交互只出一条 ui 控件
  /// 事件。此前基础控件在已接 key 时两条都发，是同一类冗余（2026-12-13 清）。
  void tap(String widget, String label) {
    if (!enabled) return;
    event('ui', 'tap', data: {'widget': widget, 'label': label});
  }

  /// 用户实际操作控件时的**完整事实**（2026-12-07，UI 测试自动化基础）。
  ///
  /// 这是 ui 控件事件的**唯一**通道（2026-12-13 起单通道，旧通道 `uiControl`
  /// 已删）：一次交互只出一条 `control.hit`，同时带稳定 id、几何与值，离线
  /// 工具据此把一次真实点击换算成不依赖分辨率的相对坐标。
  ///
  /// 实现要点：
  /// - 用 `context.findRenderObject()` 取 RenderBox。控件没挂载（dispose
  ///   竞态、或首次 build 尚未 layout）时安静返回，调试总线绝不反过来抛错。
  /// - 坐标一律**逻辑像素**（Flutter 内部口径）；物理像素与系统缩放另记，
  ///   供回放时还原 DPI 环境（§5 坐标模型）。
  /// - 只记录控件矩形与点击点，**不记录任何用户输入内容**（隐私边界）。
  ///
  /// [param] 是参数绑定控件的引擎参数 id（如 `reverb.wet`），写进 `control.hit`
  /// 的 `param` 字段：UI→DSP 链路核对据此按引擎 id 与 `param.send` /
  /// `engine.ack` 对账（原先由旧通道 `uiControl` 另发一条事件承担，已并入）。
  /// 只有拿得到 `ParamSpec` 的调用方才传——手写控件的录制 id 形如
  /// `param.xxx` 只是命名约定，不保证等于引擎 id，不传就不写这个字段，
  /// 免得核对脚本报出假的「缺回执」。
  void controlHit(
    String id, {
    required BuildContext context,
    String widget = 'param',
    String? section,
    String? param,
    String? label,
    Object? value,
    Offset? globalPoint,
  }) {
    if (!enabled || id.isEmpty) return;
    registerControl(id, kind: widget);
    _hitSeen.add(id);

    // 非 final：try 与 catch 两个分支各自赋值（Dart 不允许 final 局部变量
    // 在 try/catch 中重复赋值）。默认值即「未取到」的诚实表示。
    Map<String, Object?> geo = const {'geometry': 'unknown'};
    try {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) {
        event(
          'ui',
          'control.hit',
          data: {
            'id': id,
            'widget': widget,
            'section': ?section,
            'param': ?param,
            'label': ?label,
            'value': ?value,
            'geometry': 'unavailable',
          },
        );
        return;
      }
      final topLeft = box.localToGlobal(Offset.zero);
      final size = box.size;
      final vp = _viewportOf(context);
      final dpr = _dprOf(context);
      final screen = _screenSize();
      final gp = globalPoint ?? topLeft + size.center(Offset.zero);
      geo = {
        'rect': {
          'x': _r(topLeft.dx),
          'y': _r(topLeft.dy),
          'w': _r(size.width),
          'h': _r(size.height),
        },
        // 点击点相对控件左上角：滑块拖拽的起点位置决定行为，必须记下来。
        'localPoint': {
          'x': _r(gp.dx - topLeft.dx),
          'y': _r(gp.dy - topLeft.dy),
        },
        'viewport': {'w': _r(vp.width), 'h': _r(vp.height)},
        'dpr': dpr,
        if (screen != null) 'screen': {'w': screen.$1, 'h': screen.$2},
      };
    } catch (e) {
      // 取几何失败（控件在首帧布局中、或被裁剪树挡住）不得影响交互本身。
      geo = {'geometry': 'error: $e'};
    }

    event(
      'ui',
      'control.hit',
      data: {
        'id': id,
        'widget': widget,
        'section': ?section,
        'param': ?param,
        'label': ?label,
        'value': ?value,
        'geo': geo,
      },
    );

    /* 交互延迟（2026-12-07）：从「指针按下」到「控件发出本次改动」的耗时。
     *
     * 只消费一次：一次按下对应的第一个 controlHit 就是用户真正意图的那次；
     * 滑块拖动会连续触发 onChanged，后续的都算拖拽过程，不是新交互。
     * 超过 2 秒视为无关（用户可能只是移开鼠标后又点了一次），不复用。 */
    final clock = _pointerClock;
    if (clock != null) {
      _pointerClock = null;
      final ms = clock.elapsedMicroseconds / 1000.0;
      if (ms <= 2000) {
        interactionLatency(id: id, pointerToCommitMs: ms);
      }
    }
  }

  /// 会话头：每次启动写一条，记录环境（测试回放须对齐同一组值）。
  void sessionHeader({
    required double dpr,
    required Size logicalSize,
    required Size viewport,
    String locale = '',
    String themeId = '',
    String buildType = '',
    String osDisplay = '',
  }) {
    if (!enabled) return;
    final screen = _screenSize();
    event(
      'lifecycle',
      'session.header',
      data: {
        'session': _session,
        'dpr': dpr,
        'logicalSize': {
          'w': _r(logicalSize.width),
          'h': _r(logicalSize.height),
        },
        'viewport': {'w': _r(viewport.width), 'h': _r(viewport.height)},
        'physicalSize': {
          'w': (logicalSize.width * dpr).round(),
          'h': (logicalSize.height * dpr).round(),
        },
        if (screen != null) 'screen': {'w': screen.$1, 'h': screen.$2},
        'locale': locale,
        'themeId': themeId,
        'buildType': buildType,
        'os': osDisplay,
      },
    );
  }

  /// 性能采样（2026-12-07）：由 main 侧的 FrameTiming 聚合后调用。
  void frameSample({
    required double fps,
    required double buildMs,
    required double rasterMs,
    double? maxBuildMs,
    double? maxRasterMs,
    required int jankFrames,
    required int windowMs,
    String route = '',
  }) {
    if (!enabled) return;
    event(
      'perf',
      'frame.sample',
      data: {
        'fps': _r(fps),
        'buildMs': _r(buildMs),
        'rasterMs': _r(rasterMs),
        if (maxBuildMs != null) 'maxBuildMs': _r(maxBuildMs),
        if (maxRasterMs != null) 'maxRasterMs': _r(maxRasterMs),
        'jankFrames': jankFrames,
        'windowMs': windowMs,
        'route': route,
      },
    );
  }

  /// WASAPI 泵卡顿诊断快照（批 I，2026-12-24）：音频 isolate 每 10s / 收尾
  /// 经 wasapiPerf 事件上报，主 isolate 转写为 perf/wasapi.stats。
  void wasapiStats(Map<String, Object?> stats) {
    if (!enabled) return;
    event('perf', 'wasapi.stats', data: stats);
  }

  /// 滚动事件（2026-12-16 补）。
  ///
  /// 为什么必须录：滚动后所有控件的 `geo.rect` 都是「滚动后的坐标」。
  /// 回放时若不知道「此时滚到了哪」，后续每个 `expectRelRect` 都会错位
  /// 那个滚动量（与上一轮 127px 错位同一类问题）。
  ///
  /// 只在**滚动停止**（`ScrollEndNotification`）时记一条，避免滚动过程
  /// 每帧一条把 trace 写爆。字段与 `control.hit` 的 `geo` 同口径。
  ///
  /// [id] 用来回放时定位同一个可滚控件（如 `page.scroll`）。
  void scroll(
    String id, {
    required BuildContext context,
    required double offset,
    double? maxExtent,
    String axis = 'vertical',
  }) {
    if (!enabled || id.isEmpty) return;
    try {
      final vp = _viewportOf(context);
      event(
        'ui',
        'scroll',
        data: {
          'id': id,
          'offset': _r(offset),
          if (maxExtent != null) 'maxExtent': _r(maxExtent),
          'axis': axis,
          'viewport': {'w': _r(vp.width), 'h': _r(vp.height)},
          'dpr': _dprOf(context),
        },
      );
    } catch (e) {
      // swallow: 滚动录制失败不得影响滚动本身（仅诊断数据丢失）
    }
  }

  /// 交互延迟：指针按下 → 该控件发出参数命令（→ 引擎回执）的耗时。
  void interactionLatency({
    required String id,
    required double pointerToCommitMs,
    double? pointerToAckMs,
    int frameCount = 0,
  }) {
    if (!enabled) return;
    event(
      'perf',
      'interaction.latency',
      data: {
        'id': id,
        'pointerToCommitMs': _r(pointerToCommitMs),
        if (pointerToAckMs != null) 'pointerToAckMs': _r(pointerToAckMs),
        'frameCount': frameCount,
      },
    );
  }

  /// 保留一位小数：坐标精度足够，又避免 JSONL 里出现长浮点串。
  static double _r(double v) => double.parse(v.toStringAsFixed(1));

  Size _viewportOf(BuildContext context) {
    final mq = MediaQuery.of(context);
    return mq.size;
  }

  double _dprOf(BuildContext context) =>
      MediaQuery.of(context).devicePixelRatio;

  /// 屏幕物理像素：由 main 注入（core 层不得直接依赖 window_manager）。
  /// 未注入时回落到 `PlatformDispatcher.displays`（Flutter 3.13+ 自带，
  /// 桌面端可用），仍取不到则返回 null——宁可缺字段，也不错报。
  (int, int)? _screenSize() {
    final injected = screenPhysical;
    if (injected != null) return injected;
    try {
      final d = PlatformDispatcher.instance.displays;
      if (d.isEmpty) return null;
      // 取最大的那块（主屏在多数配置下就是最大或第一块）。
      var w = 0.0, h = 0.0;
      for (final disp in d) {
        if (disp.size.width * disp.size.height > w * h) {
          w = disp.size.width;
          h = disp.size.height;
        }
      }
      if (w <= 0 || h <= 0) return null;
      return (w.round(), h.round());
    } catch (e) {
      // swallow: 显示器探测失败不影响主流程（仅供 HUD 定位）。
      return null;
    }
  }

  /// 根级指针兜底：即使某个自定义控件没有语义标签，也能看到“点了哪里”。
  /// 最近一次指针按下的时刻与位置（交互延迟的起点）。
  ///
  /// 为什么在 pointer() 里记：它是根级 Listener，任何点击都先经过它。
  /// 控件层拿不到「用户按下」这个时刻（onChanged 是拖动过程中反复触发的），
  /// 只能靠这里留一个起点。
  Stopwatch? _pointerClock;

  void pointer(double x, double y) {
    if (!enabled) return;
    _pointerClock = Stopwatch()..start();
    event(
      'ui',
      'pointer',
      data: {'x': x.toStringAsFixed(1), 'y': y.toStringAsFixed(1)},
    );
  }

  void command(String cmd, Map<String, dynamic> payload) {
    if (!enabled) return;
    final data = <String, Object?>{'cmd': cmd};
    for (final e in payload.entries) {
      if (e.key == 'cmd') continue;
      data[e.key] = e.value;
    }
    event('command', 'send', data: data);
  }

  void paramSent(String id, Object? value, {String kind = 'param'}) {
    if (!enabled) return;
    event('param', 'send', data: {'id': id, 'value': value, 'kind': kind});
  }

  void paramAck(String id, int rc, int tookMs, {Object? value, String? msg}) {
    if (!enabled) return;
    if (rc == 0) _acked.add(id);
    event(
      'engine',
      'ack',
      data: {
        'id': id,
        'value': ?value,
        'rc': rc,
        'tookMs': tookMs,
        if (msg != null && msg.isNotEmpty) 'msg': msg,
      },
    );
  }

  void log(String cat, String message) {
    if (!enabled) return;
    event(cat, 'log', data: {'message': message});
  }

  void flush() {
    if (_pending.isEmpty || _file == null) return;
    try {
      final chunk = _pending.toString();
      _file!.writeStringSync(chunk);
      _pending.clear();
      _file!.flushSync();
      _bytesWritten += chunk.length;
      if (_bytesWritten > kLogRotateCapBytes) _rotateTraceFile();
    } catch (e) {
      _pending.clear();
      if (!_flushWarned) {
        _flushWarned = true;
        debugPrint('[DebugTrace] flush failed: $e');
      }
    }
  }

  /// 会话内写量超上限时轮转：关句柄 → 改名备份 → 重开（审计·低4）。
  void _rotateTraceFile() {
    try {
      _file?.closeSync();
    } catch (e) {
      debugPrint('[DebugTrace] rotate close failed: $e');
    }
    _file = null;
    rotateLogFileIfOversized(logPath, 0);
    try {
      _file = File(logPath).openSync(mode: FileMode.append);
      _bytesWritten = 0;
    } catch (e) {
      enabled = false;
      debugPrint('[DebugTrace] reopen after rotate failed: $e');
    }
  }

  Map<String, Object?>? _sanitize(Map<String, Object?>? data) {
    if (data == null) return null;
    final out = <String, Object?>{};
    for (final e in data.entries) {
      final v = e.value;
      if (v is String && v.length > 240) {
        out[e.key] = '${v.substring(0, 240)}…(${v.length} chars)';
      } else {
        out[e.key] = v;
      }
    }
    return out;
  }
}

/* ---- 基础交互控件的录制接入（UI 录制 S2，2026-12-13 合并为单通道）----
 *
 * 这是 ui 控件事件的**唯一**机制：基础控件带 `ValueKey<String>` 时，key 就是
 * 录制 id，控件自己在**构建期登记**、在**被点到时自报**（带自身几何）。
 * 调用方只管把 key、`traceSection`（回放时加载哪一页/哪一类）和参数绑定
 * 控件的 `traceParam`（引擎参数 id）传进来，不再各自手写 controlHit。
 * 2026-12-13 之前 ParamSwitch / ParamChoiceChips 等由调用方自报、key 挂在
 * 外层 KeyedSubtree 上，两套写法并存，是重复上报的来源（owner 裁定
 * 「只留一套、不要冗余」）。
 *
 * 没接 key 的实例不上报、不登记，只退化发一条 `ui.tap`（类别 + 可读
 * label）供调试面板看个大概，不能回放；接了 key 的只出 `control.hit`。
 *
 * id 与 key 必须同源：生成器对每一步做 `find.byKey(ValueKey(id))`，并断言
 * 该控件的矩形等于录制矩形（设计文档 §6.4）。id 另起一套名字就会
 * 「录得到、找不到」。
 *
 * `traceSection` 原样写进 `control.hit` 的 section：生成器据它决定回放时
 * 加载哪一页、特效页加载哪一类；不传则按特效页 front 类处理，卡在别的类
 * 里的控件会找不到。
 *
 * 适用：AuraSwitch / AuraChip / AuraChoiceChip / AuraSegmented / AuraDropdown
 * （lib/ui/chrome.dart、lib/ui/widgets.dart）。自己绘制、拿不到基础控件的
 * （ValueSlider、外壳的导航与电源键、插件页的行内控件）直接调
 * `DebugTrace.controlHit`，口径相同。
 */

/// 控件带 `ValueKey<String>` 时返回它作为录制 id，否则 null。
String? baseControlTraceId(Key? key) =>
    key is ValueKey<String> ? key.value : null;

/// 基础控件构建期登记：覆盖率分母才含未被点到的控件。[traceId] 为 null 时
/// 什么都不做。
void registerBaseControl(String? traceId, {required String widget}) {
  if (traceId == null) return;
  DebugTrace.instance.registerControl(traceId, kind: widget);
}

/// 基础控件的几何自报；[traceId] 为 null（未接 key）时什么都不做。
/// [param] 是参数绑定控件的引擎参数 id，原样写进 `control.hit`。
void baseControlHit(
  String? traceId, {
  required BuildContext context,
  required String widget,
  String? section,
  String? param,
  String? label,
  Object? value,
}) {
  if (traceId == null) return;
  DebugTrace.instance.controlHit(
    traceId,
    context: context,
    widget: widget,
    section: section,
    param: param,
    label: label,
    value: value,
  );
}
