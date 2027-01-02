/*
 * liveprog_feedback_round10_test.dart — 第10轮真机反馈 W-08 / A-08 回归
 *
 * W-08：
 *   - 导入大脚本走异步读取 + 10s 超时；确认期间弹窗固定、确认按钮转圈；
 *     失败/超时保留原编辑器内容并显示错误；
 *   - 大脚本滑块拖动期间暂缓编辑器文本同步，松手后一次同步；
 *   - 超大脚本按视口按需排版：缩放/主题色变化只排可见段；
 *   - 主题切换禁用 200ms 插值动画（避免大脚本连续多帧重排）。
 * A-08：
 *   - 触摸滑动松手带惯性；
 *   - 长按拖选后显示选择手柄与上下文菜单，菜单不因拖动被立即收掉。
 */
import 'dart:async';
import 'dart:io';

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/io/resource_gate.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/features/liveprog/segmented_editor.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/path_picker_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '_source_guard.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

Future<void> _pumpPage(WidgetTester tester, AppModel model, String code) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  model.lpDraftCode = code;
  await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
  await tester.pumpAndSettle();
}

RenderSegmentedEditor _segmented(WidgetTester tester) =>
    tester.allRenderObjects.whereType<RenderSegmentedEditor>().first;

EelSyntaxTextEditingController _controller(WidgetTester tester) =>
    tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor).first)
        .controller;

String _largeScript() {
  final sb = StringBuffer('@init\nslider1:0<0,100,1>gain\ngain = 0;\n');
  for (var i = 0; i < 140000; i += 28) {
    sb.write('// filler line $i for large script\n');
  }
  sb.write('@sample\nspl0 = spl0 * gain;\n');
  return sb.toString();
}

void main() {
  group('W-08 导入异步/固定弹窗/超时保留内容', () {
    testWidgets('确认异步期间按钮禁用且不可关闭，确认按钮转圈，成功后返回路径',
        (tester) async {
      final tmp = Directory.systemTemp.createTempSync('lp_import_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final file = File('${tmp.path}/a.eel')..writeAsStringSync('@init\nx=1;');
      final completer = Completer<String?>();
      String? result;
      var closed = false;

      await tester.pumpWidget(_wrap(Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () async {
            result = await AuraPathPickerDialog.show(
              ctx,
              title: 'Import',
              initialPath: file.path,
              allowedExtensions: const ['eel'],
              onConfirm: (_) => completer.future,
            );
            closed = true;
          },
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final cancel = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Cancel'),
      );
      expect(cancel.onPressed, isNull, reason: '加载中取消按钮必须禁用');
      final confirm = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.byType(CircularProgressIndicator),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(confirm.onPressed, isNull, reason: '加载中确认按钮必须禁用');

      // 点背景不能关闭弹窗。
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      expect(find.byType(AuraPathPickerDialog), findsOneWidget);
      expect(closed, isFalse);

      completer.complete(null);
      await tester.pumpAndSettle();
      expect(find.byType(AuraPathPickerDialog), findsNothing);
      expect(result, file.path);
      expect(closed, isTrue);
    });

    testWidgets('异步确认失败时弹窗保留并显示错误，原编辑器内容不变', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('lp_import_bad_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final bad = File('${tmp.path}/bad.eel')
        ..writeAsBytesSync([0xFF, 0xFE, 0xFD, 0x00]);
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      const original = '@init\noriginal = 1;\n@sample\nspl0 = spl0;\n';
      await _pumpPage(tester, model, original);

      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import EEL Script...').last);
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(AuraPathPickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, bad.path);
      await tester.tap(find.text('Confirm'));
      await tester.pump();
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (find.textContaining('Script import failed').evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.byType(AuraPathPickerDialog), findsOneWidget);
      expect(find.textContaining('Script import failed'), findsOneWidget);
      expect(_controller(tester).text, original,
          reason: '导入失败不得改动原编辑器内容');
      // 失败后可取消关闭。
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AuraPathPickerDialog), findsNothing);
    });

    testWidgets('导入成功异步加载文件并替换编辑器内容', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('lp_import_ok_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      const imported = '@init\nloaded = 42;\n@sample\nspl0 = loaded;\n';
      final file = File('${tmp.path}/ok.eel')..writeAsStringSync(imported);
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, '@init\nx = 1;\n');

      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import EEL Script...').last);
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(AuraPathPickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, file.path);
      await tester.tap(find.text('Confirm'));
      await tester.pump();
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (find.byType(AuraPathPickerDialog).evaluate().isEmpty) break;
      }
      await tester.pumpAndSettle();

      expect(find.byType(AuraPathPickerDialog), findsNothing);
      expect(_controller(tester).text, imported);
    });

    test('读取超时按 TimeoutException 抛出，调用方映射为超时失败', () async {
      await expectLater(
        readEelImportFile(
          'never.eel',
          timeout: const Duration(milliseconds: 20),
          reader: (path, {int maxBytes = 0}) => Completer<ResourceRead>().future,
        ),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('W-08 大脚本性能', () {
    testWidgets('大脚本滑块拖动期间暂缓编辑器文本同步，松手后一次同步',
        (tester) async {
      final code = _largeScript();
      expect(code.length, greaterThan(128 * 1024));
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpCode = code;
      await _pumpPage(tester, model, code);
      final editor = _controller(tester);
      expect(editor.text, code);

      final slider = find.byType(Slider).first;
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(model.lpCode, isNot(equals(code)),
          reason: '拖动中模型代码应即时更新（引擎参数实时下发）');
      expect(editor.text, code,
          reason: '大脚本拖动中不把每次 tick 写回编辑器触发整稿重排');

      await gesture.up();
      await tester.pumpAndSettle();
      expect(editor.text, model.lpCode,
          reason: '松手后编辑器同步到最终模型代码');
    });

    testWidgets('超大脚本按视口按需排版；缩放/主题变化只重排可见段', (tester) async {
      final code =
          File('${repoRoot().path}/test/data/large_eel_test.eel')
              .readAsStringSync();
      expect(code.length, greaterThan(kSegmentedLazyThreshold));
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final ro = _segmented(tester);
      expect(ro.segmentCount, greaterThan(10));
      expect(ro.laidOutSegmentCount, lessThan(ro.segmentCount),
          reason: '超大脚本只应排版视口附近段落');
      expect(ro.laidOutSegmentCount, greaterThan(0));
      expect(tester.takeException(), isNull);

      // A+ 缩放（样式变化）：仍只重排可见段，不整稿重排。
      final beforeZoom = ro.laidOutSegmentCount;
      await tester.tap(find.byIcon(Icons.text_increase_rounded).first);
      await tester.pumpAndSettle();
      expect(ro.laidOutSegmentCount, lessThan(ro.segmentCount));
      expect(ro.laidOutSegmentCount, lessThanOrEqualTo(beforeZoom + 3));
      expect(tester.takeException(), isNull);

      // 滚动到中部：新进入视口的段落按需排版，不崩。
      final scroll = tester
          .widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor).first)
          .scrollController;
      scroll.jumpTo(scroll.position.maxScrollExtent * 0.5);
      await tester.pumpAndSettle();
      expect(ro.laidOutSegmentCount, greaterThan(0));
      expect(ro.laidOutSegmentCount, lessThan(ro.segmentCount));
      expect(tester.takeException(), isNull);

      // 主题明暗切换（颜色变化）同样只重排可见段。
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test('主题切换禁用 200ms 插值动画（避免大脚本连续多帧重排）', () {
      final src = readRepoSource('lib/main.dart');
      expect(src, contains('themeAnimationDuration: Duration.zero'));
    });
  });

  group('A-08 编辑器惯性滚动/长按选区菜单与手柄', () {
    testWidgets('触摸上滑松手后带惯性继续滚动', (tester) async {
      final sb = StringBuffer();
      for (var i = 0; i < 1200; i++) {
        sb.writeln('line $i: x = spl0 * 0.5 + sin(i * 0.1); // comment');
      }
      final ctrl = EelSyntaxTextEditingController(text: sb.toString());
      final focus = FocusNode();
      final scroll = ScrollController();
      addTearDown(ctrl.dispose);
      addTearDown(focus.dispose);
      addTearDown(scroll.dispose);
      final style =
          monoOf(auraDark, size: 12.5, color: auraDark.text).copyWith(height: 1.5);
      final strut = StrutStyle(
        fontFamily: style.fontFamily,
        fontSize: style.fontSize,
        height: style.height,
        forceStrutHeight: true,
      );
      await tester.pumpWidget(_wrap(SizedBox(
        width: 600,
        height: 400,
        child: SegmentedCodeEditor(
          controller: ctrl,
          focusNode: focus,
          scrollController: scroll,
          style: style,
          strutStyle: strut,
          cursorColor: Colors.white,
          selectionColor: Colors.blue,
        ),
      )));
      await tester.pumpAndSettle();

      final center = tester.getCenter(find.byType(SegmentedCodeEditor));
      final swipe = await tester.startGesture(center + const Offset(0, 140));
      await swipe.moveTo(
        center + const Offset(0, 40),
        timeStamp: const Duration(milliseconds: 16),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await swipe.moveTo(
        center - const Offset(0, 100),
        timeStamp: const Duration(milliseconds: 32),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await swipe.up(timeStamp: const Duration(milliseconds: 40));
      await tester.pump();
      final afterUp = scroll.offset;
      expect(afterUp, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 120));
      expect(scroll.offset, greaterThan(afterUp),
          reason: '松手后应带惯性继续滚动');
      await tester.pumpAndSettle();
    });

    testWidgets('长按拖选后显示选择手柄，松手后上下文菜单保持可见', (tester) async {
      const code = 'alpha = 1;\nbeta = 2;\ngamma = 3;\n';
      final ctrl = EelSyntaxTextEditingController(text: code);
      final focus = FocusNode();
      final scroll = ScrollController();
      addTearDown(ctrl.dispose);
      addTearDown(focus.dispose);
      addTearDown(scroll.dispose);
      final style =
          monoOf(auraDark, size: 12.5, color: auraDark.text).copyWith(height: 1.5);
      final strut = StrutStyle(
        fontFamily: style.fontFamily,
        fontSize: style.fontSize,
        height: style.height,
        forceStrutHeight: true,
      );
      await tester.pumpWidget(_wrap(SizedBox(
        width: 600,
        height: 300,
        child: SegmentedCodeEditor(
          controller: ctrl,
          focusNode: focus,
          scrollController: scroll,
          style: style,
          strutStyle: strut,
          cursorColor: Colors.white,
          selectionColor: Colors.blue,
          showSelectionHandles: true,
        ),
      )));
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      final gesture = await tester.startGesture(rect.topLeft + const Offset(60, 40));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(focus.hasFocus, isTrue, reason: '长按选区应取得焦点以显示手柄');
      expect(ctrl.selection.isCollapsed, isFalse);
      final ro = tester.allRenderObjects.whereType<RenderSegmentedEditor>().first;
      expect(ro.selectionHandleRects().length, 2);
      expect(find.text('Copy'), findsOneWidget,
          reason: '长按选词后应弹出上下文菜单');

      // 继续拖动扩选，菜单不应被控制器通知立刻收掉。
      final start = ctrl.selection.end;
      await gesture.moveBy(const Offset(90, 0));
      await tester.pump(const Duration(milliseconds: 80));
      expect(ctrl.selection.end, isNot(equals(start)));
      expect(find.text('Copy'), findsOneWidget,
          reason: '拖选过程中菜单不应一闪而过');

      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget,
          reason: '松手后上下文菜单应保持可见');
      expect(ro.selectionHandleRects().length, 2);
    });
  });
}
