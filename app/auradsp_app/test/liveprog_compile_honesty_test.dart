/*
 * liveprog_compile_honesty_test.dart — 脚本页编译状态诚实化（2026-12-27）。
 *
 * 背景：大脚本一点编译就显示「编译成功」，worker 10 秒超时回执到达后顶部
 * 仍是成功、右下仍是就绪。根因是页面拿全局运行状态 lpStatus + 5 秒兜底
 * 定时器推断「这次编译完成」。现在完成与否只认这次请求自己的回执
 * （LiveprogCompileTracker）：
 *   - 在途：顶部「编译中」、右下「未编译」；引擎回报的旧状态不算完成；
 *   - 成功回执：显示成功，且不再附带编译耗时；
 *   - 超时回执：编译失败 + 结构化超时文案，右下「未编译」，应用保持禁用；
 *   - 回执丢失（30 秒看门狗到期 / 音频 isolate 重启）：按「未载入」记，
 *     同样是编译失败，绝不留「未知」——未知会让页面退回看引擎全局状态。
 */
import 'dart:io';
import 'dart:isolate';

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/liveprog/compile_tracker.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart' show Status;
import 'package:auradsp_app/features/liveprog/segmented_editor.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/features/liveprog/toolbar/liveprog_ide_toolbar.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

AppLocalizations get _en => lookupAppLocalizations(const Locale('en'));

const _oldCode = '@init\nold = 1;\n@sample\nspl0 *= old;\n';
final String _bigCode =
    '@init\n${'x = spl0 * 0.5; // line\n' * 4000}@sample\nspl0 *= 0.5;\n';

void _receipt(AppModel model, String id, int seq,
    {bool ok = true, int tookMs = 0, bool timedOut = false}) {
  model.handleMessageForTesting({
    'evt': 'paramResult',
    'id': id,
    'value': 'len=1',
    'rc': ok ? 0 : Status.eState,
    'msg': ok ? null : 'liveprog worker timeout after 10000ms (op=compile)',
    'tookMs': tookMs,
    'reqSeq': seq,
    if (timedOut) 'timedOut': true,
  });
}

Finder _badgeText(String text) => find.descendant(
      of: find.byKey(const ValueKey('liveprog-status-badge')),
      matching: find.text(text),
    );

void main() {
  group('LiveprogCompileTracker（纯状态机）', () {
    test('提交即在途；带同号的成功回执才结束并落结果', () {
      final t = LiveprogCompileTracker();
      expect(t.pending, isFalse);
      expect(t.outcomeOk, isNull);
      final seq = t.submit();
      expect(seq, 1);
      expect(t.pending, isTrue);
      expect(t.tookMs, -1);
      t.onResult(seq: seq, superseded: false, ok: true, tookMs: 7);
      expect(t.pending, isFalse);
      expect(t.outcomeOk, isTrue);
      expect(t.tookMs, 7);
      expect(t.outcomeTimedOut, isFalse);
    });

    test('连点编译：更早一次的回执只销账，不覆盖最新一次的结果', () {
      final t = LiveprogCompileTracker();
      final a = t.submit();
      final b = t.submit();
      expect(t.pending, isTrue);
      // A 先完成且失败——不是最新一次的，不能落账。
      t.onResult(seq: a, superseded: false, ok: false, tookMs: 3);
      expect(t.pending, isTrue, reason: 'B 仍在途');
      expect(t.outcomeOk, isNull, reason: 'A 的结果不属于最新一次');
      // B 成功。
      t.onResult(seq: b, superseded: false, ok: true, tookMs: 11);
      expect(t.pending, isFalse);
      expect(t.outcomeOk, isTrue);
      expect(t.tookMs, 11);
    });

    test('superseded 回执销在途账、不落结果；被顶替后仍以在途的那次为准', () {
      final t = LiveprogCompileTracker();
      final a = t.submit();
      final b = t.submit();
      t.onResult(seq: b, superseded: true, ok: false, tookMs: 0);
      expect(t.outcomeOk, isNull);
      t.onResult(seq: a, superseded: false, ok: true, tookMs: 5);
      // 最新序号属于已被顶替的 B，A 的成功回执只销账不落结果：
      // 到此没有在途、也没有可认领的结果（诚实：未知）。
      expect(t.pending, isFalse);
      expect(t.outcomeOk, isNull);
    });

    test('后台热重载（无序号）的回执：前台在途时不落账；空闲时才落账', () {
      final t = LiveprogCompileTracker();
      t.submit();
      t.onResult(seq: null, superseded: false, ok: false, tookMs: 1);
      expect(t.pending, isTrue, reason: '后台回执不得结束前台编译的在途');
      expect(t.outcomeOk, isNull);
      t.settle();
      t.onResult(seq: null, superseded: false, ok: true, tookMs: 2);
      expect(t.outcomeOk, isTrue);
      expect(t.tookMs, 2);
    });

    test('超时回执带 timedOut；settle 只解除在途不写结果；reset 清空', () {
      final t = LiveprogCompileTracker();
      final seq = t.submit();
      t.onResult(seq: seq, superseded: false, ok: false, tookMs: 0, timedOut: true);
      expect(t.outcomeOk, isFalse);
      expect(t.outcomeTimedOut, isTrue);
      expect(t.outcomeLost, isFalse, reason: '引擎判的超时不是回执丢失');

      t.submit();
      t.settle();
      expect(t.pending, isFalse);
      expect(t.outcomeOk, isFalse, reason: 'settle 不改写结果');
      t.reset();
      expect(t.outcomeOk, isNull);
      expect(t.outcomeTimedOut, isFalse);
      expect(t.outcomeLost, isFalse);
      expect(t.tookMs, -1);
    });

    test('markLost：回执丢失解除在途并按「未载入」记，不留未知', () {
      final t = LiveprogCompileTracker();
      final seq = t.submit();
      t.markLost();
      expect(t.pending, isFalse);
      expect(t.outcomeOk, isFalse, reason: '结果未知不得留 null（页面会退回看全局状态）');
      expect(t.outcomeLost, isTrue);
      expect(t.outcomeTimedOut, isFalse);
      expect(t.tookMs, -1);

      // 回执迟到且序号仍是最新一次：照常落账，丢失标记随之清除。
      t.onResult(seq: seq, superseded: false, ok: true, tookMs: 9);
      expect(t.outcomeOk, isTrue);
      expect(t.outcomeLost, isFalse);
      expect(t.tookMs, 9);

      // 看门狗口径：丢失 + 超时同文案。
      t.submit();
      t.markLost(timedOut: true);
      expect(t.outcomeLost, isTrue);
      expect(t.outcomeTimedOut, isTrue);
      // 下一次提交不得继承上一次的丢失标记。
      t.submit();
      expect(t.outcomeLost, isFalse);
      expect(t.outcomeTimedOut, isFalse);
      expect(t.pending, isTrue);
      t.reset();
      expect(t.outcomeLost, isFalse);
    });
  });

  group('AppModel 编译回执认领', () {
    test('立体声：下发即在途；回执结束；耗时只记最新一次', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setLiveprogCode('@init\nx = 1;\n@sample\nspl0 *= x;\n');
      expect(model.lpCompile.pending, isTrue);
      expect(model.lpCompileMs, -1);
      expect(model.lpError, isNull);
      _receipt(model, 'liveprog.code', model.lpCompile.seq,
          ok: true, tookMs: 42);
      expect(model.lpCompile.pending, isFalse);
      expect(model.lpCompile.outcomeOk, isTrue);
      expect(model.lpCompileMs, 42);
    });

    test('多声道编译失败落 lpMcError（此前 MC 失败在编辑页无任何呈现）', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setLiveprogMcCode('@init\nx = 1;\n@sample\nspl0 *= x;\n');
      expect(model.lpMcCompile.pending, isTrue);
      _receipt(model, 'liveprogmc.code', model.lpMcCompile.seq, ok: false);
      expect(model.lpMcCompile.pending, isFalse);
      expect(model.lpMcCompile.outcomeOk, isFalse);
      expect(model.lpMcError, contains('worker timeout'));
      expect(model.lpError, isNull, reason: '不得串到立体声目标');
    });

    test('超时回执带结构化 timedOut 标记', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setLiveprogCode('@init\nx = 1;\n@sample\nspl0 *= x;\n');
      _receipt(model, 'liveprog.code', model.lpCompile.seq,
          ok: false, timedOut: true);
      expect(model.lpCompile.outcomeTimedOut, isTrue);
      expect(model.lpCompile.outcomeOk, isFalse);
    });

    test('isolate 重启后不再宣称在编译（旧在途回执已随重启丢失）', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      final port = ReceivePort();
      addTearDown(port.close);
      // 先让 isolate 就绪：之后的下发直接送达（不进就绪前暂存队列）。
      model.handleMessageForTesting({'evt': 'isoReady', 'port': port.sendPort});
      model.setLiveprogCode('@init\nx = 1;\n@sample\nspl0 *= x;\n');
      expect(model.lpCompile.pending, isTrue);
      // isolate 重启：在途回执丢失，按「未载入 + 中断」记。
      model.handleMessageForTesting({'evt': 'isoReady', 'port': port.sendPort});
      expect(model.lpCompile.pending, isFalse);
      expect(model.lpCompile.outcomeOk, isFalse, reason: '结果未知不得当成功，也不得留空');
      expect(model.lpCompile.outcomeLost, isTrue);
      expect(model.lpCompile.outcomeTimedOut, isFalse);
      expect(model.lpError, isNull, reason: '中断不是引擎报错，不写错误原文');
    });

    test('isolate 就绪时没有在途编译（启动路径）：不得把「从未编译」写成失败', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      final port = ReceivePort();
      addTearDown(port.close);
      model.handleMessageForTesting({'evt': 'isoReady', 'port': port.sendPort});
      expect(model.lpCompile.outcomeOk, isNull);
      expect(model.lpCompile.outcomeLost, isFalse);
      expect(model.lpMcCompile.outcomeOk, isNull);
      expect(model.lpMcCompile.outcomeLost, isFalse);
    });

    test('isolate 源码契约：setParamStr 读取 reqSeq，两类 paramResult 都原样回传', () {
      // 模型侧用例直接喂消息，抓不到 isolate 侧把序号弄丢的回归；isolate 的
      // 消息处理没有测试缝，按本仓既有做法钉源码契约（同 APP1-43/69）。
      final src = File('lib/engine/audio_isolate.dart').readAsStringSync();
      final dispatch = src.indexOf(
          'if (id == ParamId.lpCode || id == ParamId.lpMcCode) {');
      expect(dispatch, greaterThan(0), reason: '找不到 liveprog 的 setParamStr 分支');
      final branch = src.substring(
          dispatch, src.indexOf('unawaited(handleSetParamStr(m));', dispatch));
      expect(branch, contains("m['reqSeq'] as num?"), reason: '下发：从命令里取序号');
      expect(branch, contains('reqSeq: reqSeq,'), reason: '下发：序号随请求入队');
      expect(branch, contains("'reqSeq': ?reqSeq,"),
          reason: '引擎未就绪的立即回执也必须带序号，否则这次编译永远在途');
      expect(src, contains("'reqSeq': ?request.reqSeq,"),
          reason: '编译完成回执必须回传序号');
      expect(src, contains("if (result['timedOut'] == true) 'timedOut': true,"),
          reason: 'worker 超时标记随回执上送');
    });

    testWidgets('看门狗：30 秒仍无回执 → 解除编译中并记「未载入 + 超时」，不伪造成功',
        (tester) async {
      final model = AppModel(testing: true);
      model.liveprogCompileWatchdogForTesting = true;
      model.setLiveprogCode('@init\nx = 1;\n@sample\nspl0 *= x;\n');
      expect(model.lpCompile.pending, isTrue);
      await tester.pump(const Duration(seconds: 29));
      expect(model.lpCompile.pending, isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(model.lpCompile.pending, isFalse);
      expect(model.lpCompile.outcomeOk, isFalse);
      expect(model.lpCompile.outcomeLost, isTrue);
      expect(model.lpCompile.outcomeTimedOut, isTrue);
      // 回执迟到：序号仍是最新一次的，照常落账。
      _receipt(model, 'liveprog.code', model.lpCompile.seq, ok: true, tookMs: 3);
      expect(model.lpCompile.outcomeOk, isTrue);
      expect(model.lpCompile.outcomeLost, isFalse);
      model.dispose();
    });
  });

  group('脚本页编译状态呈现', () {
    testWidgets('大脚本编译在途：顶部编译中、右下未编译；旧状态与 5 秒兜底都不算完成', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = _en;

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      // 上一份代码已编译（状态 1、未应用）；编辑器里是尚未编译的大脚本。
      model.lpStatus = 1;
      model.lpCode = _oldCode;
      model.lpDraftCode = _bigCode;
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Compile'));
      await tester.pump();
      expect(model.lpCompile.pending, isTrue);
      expect(find.text(l.lpCompiling), findsOneWidget, reason: '顶部胶囊必须显示编译中');
      expect(_badgeText(l.lpUncompiled), findsOneWidget, reason: '右下必须是未编译');
      expect(find.text(l.lpReady), findsNothing);

      // 引擎回报的仍是上一份代码的状态 1 —— 不代表这次编译完成。
      model.handleMessageForTesting({'evt': 'liveprog', 'status': 1});
      await tester.pump();
      expect(model.lpCompile.pending, isTrue);
      expect(find.text(l.lpCompiling), findsOneWidget);
      expect(find.textContaining(l.lpCompileSuccess), findsNothing);

      // 5 秒后依旧编译中（旧实现在这里被兜底定时器清掉）。
      await tester.pump(const Duration(seconds: 6));
      expect(find.text(l.lpCompiling), findsOneWidget);
      expect(_badgeText(l.lpUncompiled), findsOneWidget);
      expect(find.text(l.lpReady), findsNothing);

      // 成功回执：显示成功，右下就绪，文案不带编译耗时。
      _receipt(model, 'liveprog.code', model.lpCompile.seq,
          ok: true, tookMs: 12345);
      model.handleMessageForTesting({'evt': 'liveprog', 'status': 1});
      await tester.pumpAndSettle();
      expect(model.lpCompile.pending, isFalse);
      expect(find.textContaining(l.lpCompileSuccess), findsOneWidget);
      expect(find.text(l.lpReady), findsOneWidget);
      expect(find.textContaining('12.3s'), findsNothing);
      expect(find.textContaining('12345'), findsNothing);
    });

    testWidgets('编译前参数校验失败（lpStatus 仍为 0）：显示真实引擎错误而非误报缺少 @init 段',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = _en;
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = _oldCode;
      final seq = model.lpCompile.submit();
      model.lpCompile.onResult(
        seq: seq,
        superseded: false,
        ok: false,
        tookMs: 1,
      );
      // 引擎长度拒绝发生在编译前，lp_status 维持初始 0。
      model.lpStatus = 0;
      model.lpError = 'liveprog.code: invalid length (1..1MiB)';
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();
      expect(find.textContaining(l.errInvalidLength), findsOneWidget,
          reason: '应显示真实的长度非法错误');
      expect(find.textContaining(l.lpErrInitMissing), findsNothing,
          reason: '不得在参数校验失败时误报缺少 @init 段');
    });

    testWidgets('worker 超时回执：编译失败 + 结构化超时文案，右下未编译，应用保持禁用', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = _en;

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpStatus = 1;
      model.lpCode = _oldCode;
      model.lpDraftCode = _bigCode;
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compile'));
      await tester.pump();

      _receipt(model, 'liveprog.code', model.lpCompile.seq,
          ok: false, timedOut: true);
      await tester.pumpAndSettle();
      // lpStatus 仍是上一份代码的 1：只看状态码会显示成功。
      expect(model.lpStatus, 1);
      expect(find.textContaining(l.lpCompileTimeout), findsOneWidget);
      expect(find.textContaining('liveprog worker timeout'), findsNothing,
          reason: '日志原文不进界面');
      // 右下徽标如实报失败（不是就绪，也不是成功）。
      expect(_badgeText(l.lpStatusError), findsOneWidget);
      expect(find.text(l.lpReady), findsNothing);
      expect(find.textContaining(l.lpCompileSuccess), findsNothing);
      // 失败回执不能把这份文本记成「已编译」：工具栏仍是未编译（脏）口径。
      expect(
        tester.widget<LiveprogIdeToolbar>(find.byType(LiveprogIdeToolbar)).isCodeDirty,
        isTrue,
      );

      // 应用按钮仍不可用。
      await tester.tap(find.text('Apply'), warnIfMissed: false);
      await tester.pump();
      expect(model.lpEnabled, isFalse);

      // 失败的在途记录必须已清：此后由模型侧发起的编译（预设/会话回放）
      // 要把「在编译的是哪份文本」记成新代码，成功后才如实显示就绪。
      const nextCode = '@init\nnext = 2;\n@sample\nspl0 *= next;\n';
      final editor = find.byType(SegmentedCodeEditor);
      final ctrl = tester.widget<SegmentedCodeEditor>(editor).controller;
      ctrl.value = TextEditingValue(
        text: nextCode,
        selection: TextSelection.collapsed(offset: nextCode.length),
      );
      await tester.pumpAndSettle();
      model.setLiveprogCode(nextCode);
      await tester.pump();
      expect(model.lpCompile.pending, isTrue);
      _receipt(model, 'liveprog.code', model.lpCompile.seq, ok: true);
      model.handleMessageForTesting({'evt': 'liveprog', 'status': 1});
      await tester.pumpAndSettle();
      expect(find.text(l.lpReady), findsOneWidget,
          reason: '新代码编译成功后必须如实显示就绪');
      expect(
        tester.widget<LiveprogIdeToolbar>(find.byType(LiveprogIdeToolbar)).isCodeDirty,
        isFalse,
      );
    });

    testWidgets('已编译的干净文本原地重编：右下如实显示编译中，而不是未编译', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = _en;

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpStatus = 1;
      model.lpCode = _oldCode;
      model.lpDraftCode = _oldCode;
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();
      expect(find.text(l.lpReady), findsOneWidget);

      await tester.tap(find.text('Compile'));
      await tester.pump();
      expect(model.lpCompile.pending, isTrue);
      expect(_badgeText(l.lpCompiling), findsOneWidget);

      _receipt(model, 'liveprog.code', model.lpCompile.seq, ok: true);
      model.handleMessageForTesting({'evt': 'liveprog', 'status': 1});
      await tester.pumpAndSettle();
      expect(find.text(l.lpReady), findsOneWidget);
    });

    testWidgets('音频 isolate 在编译途中重启：编译失败 + 中断文案，不得退回「就绪」',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = _en;

      final model = AppModel(testing: true);
      final port = ReceivePort();
      var disposed = false;
      addTearDown(() {
        if (!disposed) model.dispose();
        port.close();
      });
      model.handleMessageForTesting({'evt': 'isoReady', 'port': port.sendPort});
      // 引擎里跑着上一份代码（状态 1）；编辑器里是尚未编译的大脚本。
      model.lpStatus = 1;
      model.lpCode = _oldCode;
      model.lpDraftCode = _bigCode;
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Compile'));
      await tester.pump();
      expect(model.lpCompile.pending, isTrue);
      expect(find.text(l.lpCompiling), findsOneWidget);

      // isolate 重启：这次编译的回执永远到不了。（就绪后的模型带周期性
      // 探测定时器，pumpAndSettle 不会停，只推进两帧。）
      model.handleMessageForTesting({'evt': 'isoReady', 'port': port.sendPort});
      await tester.pump();
      await tester.pump();
      expect(model.lpCompile.pending, isFalse);
      expect(find.textContaining(l.lpCompileInterrupted), findsOneWidget);
      expect(find.text(l.lpCompiling), findsNothing);
      // 引擎状态仍是上一份代码的 1——不能被当成本次成功。
      expect(model.lpStatus, 1);
      expect(find.textContaining(l.lpCompileSuccess), findsNothing);
      expect(find.text(l.lpReady), findsNothing);
      expect(_badgeText(l.lpStatusError), findsOneWidget);
      expect(
        tester.widget<LiveprogIdeToolbar>(find.byType(LiveprogIdeToolbar)).isCodeDirty,
        isTrue,
        reason: '这份文本没有编译成功，必须仍是未编译（脏）口径',
      );
      // 就绪后的模型带周期性探测定时器：用例结束前显式释放，不留挂起 Timer。
      model.dispose();
      disposed = true;
    });

    testWidgets('30 秒看门狗到期仍无回执：编译失败 + 超时文案，不伪造成功',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = _en;

      final model = AppModel(testing: true);
      model.liveprogCompileWatchdogForTesting = true;
      addTearDown(model.dispose);
      model.lpStatus = 1;
      model.lpCode = _oldCode;
      model.lpDraftCode = _bigCode;
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Compile'));
      await tester.pump();
      expect(find.text(l.lpCompiling), findsOneWidget);

      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(model.lpCompile.pending, isFalse);
      expect(model.lpCompile.outcomeLost, isTrue);
      expect(find.textContaining(l.lpCompileTimeout), findsOneWidget);
      expect(find.text(l.lpCompiling), findsNothing);
      expect(find.textContaining(l.lpCompileSuccess), findsNothing);
      expect(find.text(l.lpReady), findsNothing);
      expect(_badgeText(l.lpStatusError), findsOneWidget);
    });
  });
}
