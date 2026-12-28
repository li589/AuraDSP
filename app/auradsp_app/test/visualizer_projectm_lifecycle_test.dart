import 'dart:async';
import 'dart:ui' as ui;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/ports/null_ports.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/visualizer/lyrics/services/media_sync_service.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_types.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';
import 'package:auradsp_app/features/visualizer/plugins/projectm_bridge_contract.dart';
import 'package:auradsp_app/features/visualizer/plugins/projectm_native_bridge.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_meters.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_stage.dart';
import 'package:auradsp_app/features/visualizer_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_Fixture> pumpPage(
    WidgetTester tester, {
    Completer<bool>? initializeGate,
    Size size = const Size(1280, 800),
  }) async {
    final window = NullWindowPort();
    final model = _TestAppModel(window: window)
      ..playing = true
      ..visiblePage.value = AppPage.visualizer
      ..visualizerConfig.value = const VisualizerConfig(
        style: VisualizerStyle.projectM,
      );
    final bridge = _FakeProjectMBridge(initializeGate: initializeGate);
    final mediaSync = MediaSyncService(
      provider: MockMediaSessionProvider(),
      hasSystemMediaSession: false,
    );
    ProjectMBridgeFactory.instance = bridge;
    addTearDown(model.dispose);
    addTearDown(() {
      ProjectMBridgeFactory.instance = MockProjectMBridge();
      bridge.dispose();
    });

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: VisualizerPage(model: model, mediaSync: mediaSync),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return _Fixture(model: model, window: window, bridge: bridge);
  }

  testWidgets(
    'projectM stops while the visualizer page is offscreen and resumes on return',
    (tester) async {
      final fixture = await pumpPage(tester);
      await tester.pump(const Duration(milliseconds: 33));
      await tester.pump(const Duration(milliseconds: 33));
      expect(fixture.bridge.renderCount, greaterThan(0));
      expect(fixture.bridge.activity.isNotEmpty, isTrue);
      expect(fixture.bridge.activity.last, isTrue);

      fixture.model.visiblePage.value = AppPage.home;
      await tester.pump();
      expect(fixture.bridge.activity.last, isFalse);
      final stoppedAt = fixture.bridge.renderCount;
      await tester.pump(const Duration(milliseconds: 330));
      expect(fixture.bridge.renderCount, stoppedAt);

      fixture.model.visiblePage.value = AppPage.visualizer;
      await tester.pump();
      expect(fixture.bridge.activity.last, isTrue);
      await tester.pump(const Duration(milliseconds: 33));
      expect(fixture.bridge.renderCount, greaterThan(stoppedAt));

      await tester.pumpWidget(const SizedBox.shrink());
      final disposedAt = fixture.bridge.renderCount;
      await tester.pump(const Duration(milliseconds: 330));
      expect(fixture.bridge.renderCount, disposedAt);
    },
  );

  testWidgets('initialization completing offscreen stays inactive', (tester) async {
    final gate = Completer<bool>();
    final fixture = await pumpPage(tester, initializeGate: gate);
    await tester.pump(const Duration(milliseconds: 33));
    expect(fixture.bridge.initializeCalls, 1);

    fixture.model.visiblePage.value = AppPage.home;
    await tester.pump();
    expect(fixture.bridge.activity.last, isFalse);
    gate.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 330));
    expect(fixture.bridge.renderCount, 0);
    expect(fixture.bridge.activity.last, isFalse);

    fixture.model.visiblePage.value = AppPage.visualizer;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 33));
    expect(fixture.bridge.renderCount, greaterThan(0));
  });

  testWidgets('ambient glow respects the appearance toggle on this page', (
    tester,
  ) async {
    final fixture = await pumpPage(tester);
    expect(find.byType(AmbientSpectrum), findsOneWidget,
        reason: '默认开启时可视化页应带氛围层');

    fixture.model.setAmbientOn(false);
    await tester.pump();
    expect(find.byType(AmbientSpectrum), findsNothing,
        reason: '「频谱光晕」关闭后本页必须整层消失（此前只门控了主页）');

    fixture.model.setAmbientOn(true);
    await tester.pump();
    expect(find.byType(AmbientSpectrum), findsOneWidget);
  });

  testWidgets('projectM follows window visibility and playback pause policy', (
    tester,
  ) async {
    final fixture = await pumpPage(tester);
    await tester.pump(const Duration(milliseconds: 33));
    await tester.pump(const Duration(milliseconds: 33));
    expect(fixture.bridge.renderCount, greaterThan(0));

    fixture.window.setVisible(false);
    await tester.pump();
    final hiddenAt = fixture.bridge.renderCount;
    await tester.pump(const Duration(milliseconds: 330));
    expect(fixture.bridge.renderCount, hiddenAt);

    fixture.window.setVisible(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 33));
    expect(fixture.bridge.renderCount, greaterThan(hiddenAt));

    fixture.model.setPlaying(false);
    await tester.pump();
    final pausedAt = fixture.bridge.renderCount;
    await tester.pump(const Duration(milliseconds: 330));
    expect(fixture.bridge.renderCount, pausedAt);

    fixture.model.setPlaying(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 33));
    expect(fixture.bridge.renderCount, greaterThan(pausedAt));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窄屏只保留核心舞台：页头与电平表隐藏', (tester) async {
    await pumpPage(tester, size: const Size(390, 800));
    await tester.pump();
    expect(find.byType(PageHeader), findsNothing,
        reason: '移动端不显示标题/峰值读数');
    expect(find.byType(VisualizerMeters), findsNothing,
        reason: '移动端不显示底部 L/R 电平与 dBFS');
    expect(find.byKey(const ValueKey('visualizer-meters')), findsNothing);
    expect(find.byType(VisualizerStage), findsOneWidget);
  });

  testWidgets('Esc 从沉浸全屏直接退回还原档，再点浮岛按钮进入软件全屏', (tester) async {
    await pumpPage(tester);
    await tester.pump();

    await tester.tap(find.byIcon(VisualizerDisplayMode.restore.icon));
    await tester.pump();
    await tester.tap(find.byIcon(VisualizerDisplayMode.stage.icon));
    await tester.pump();
    expect(find.byIcon(VisualizerDisplayMode.immersive.icon), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(
      find.byIcon(VisualizerDisplayMode.restore.icon),
      findsOneWidget,
      reason: 'Esc 应把沉浸全屏直接退回还原档（一阶段）',
    );

    // 回到还原档后再点浮岛按钮，应从一阶段进入二阶段，而不是跳回三阶段。
    await tester.tap(find.byIcon(VisualizerDisplayMode.restore.icon));
    await tester.pump();
    expect(
      find.byIcon(VisualizerDisplayMode.stage.icon),
      findsOneWidget,
      reason: '退出全屏后浮岛按钮应重新从还原档开始循环',
    );
  });

  testWidgets('返回键从沉浸全屏直接退回还原档', (tester) async {
    await pumpPage(tester);
    await tester.pump();

    await tester.tap(find.byIcon(VisualizerDisplayMode.restore.icon));
    await tester.pump();
    await tester.tap(find.byIcon(VisualizerDisplayMode.stage.icon));
    await tester.pump();
    expect(find.byIcon(VisualizerDisplayMode.immersive.icon), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      find.byIcon(VisualizerDisplayMode.restore.icon),
      findsOneWidget,
      reason: '返回键应把沉浸全屏直接退回还原档（一阶段）',
    );
  });
}

final class _Fixture {
  final _TestAppModel model;
  final NullWindowPort window;
  final _FakeProjectMBridge bridge;

  const _Fixture({
    required this.model,
    required this.window,
    required this.bridge,
  });
}

final class _TestAppModel extends AppModel {
  _TestAppModel({required super.window}) : super(testing: true);

  void setPlaying(bool value) {
    if (playing == value) return;
    playing = value;
    notifyListeners();
  }
}

final class _FakeProjectMBridge
    implements ProjectMBridge, ProjectMActivityController {
  _FakeProjectMBridge({this.initializeGate});

  final Completer<bool>? initializeGate;
  final ValueNotifier<ui.Image?> _frame = ValueNotifier<ui.Image?>(null);
  MilkdropPreset? _preset;
  bool _disposed = false;
  bool _available = false;
  bool _active = true;
  int initializeCalls = 0;
  int renderCount = 0;
  final List<bool> activity = [];

  @override
  bool get isNative => true;

  @override
  bool get isAvailable => !_disposed && _available;

  @override
  bool get isLoaded => _preset != null && isAvailable;

  @override
  String get statusDescription => 'fake projectM bridge';

  @override
  MilkdropPreset? get currentPreset => _preset;

  @override
  ui.Image? get currentFrame => _frame.value;

  @override
  ValueListenable<ui.Image?> get frameListenable => _frame;

  @override
  Future<bool> initialize({
    int width = 1280,
    int height = 720,
    double fps = 60.0,
  }) async {
    initializeCalls++;
    final ok = await (initializeGate?.future ?? Future<bool>.value(true));
    if (ok) _available = true;
    return ok;
  }

  @override
  void resize(int width, int height) {}

  @override
  bool loadPreset(MilkdropPreset preset) {
    if (!isAvailable) return false;
    _preset = preset;
    return true;
  }

  @override
  void feedPcm(List<double> pcmFrames, {int channels = 2}) {}

  @override
  int renderFrame() {
    if (!isAvailable || !_active) return -2;
    renderCount++;
    return 0;
  }

  @override
  void setActive(bool active) {
    _active = active;
    activity.add(active);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _preset = null;
    _frame.dispose();
  }
}
