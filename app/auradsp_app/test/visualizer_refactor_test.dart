import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_types.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_themes.dart';
import 'package:auradsp_app/features/visualizer/controllers/peak_physics_engine.dart';
import 'package:auradsp_app/features/visualizer/controllers/waveform_synthesizer.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';
import 'package:auradsp_app/features/visualizer/styles/style_atmosphere.dart';
import 'package:auradsp_app/features/visualizer/styles/style_cyber_grid.dart';
import 'package:auradsp_app/features/visualizer/styles/style_fluid.dart';
import 'package:auradsp_app/features/visualizer/styles/style_goniometer.dart';
import 'package:auradsp_app/features/visualizer/styles/style_gpu_shader.dart';
import 'package:auradsp_app/features/visualizer/styles/style_milkdrop.dart';
import 'package:auradsp_app/features/visualizer/styles/style_nebula_flow.dart';
import 'package:auradsp_app/features/visualizer/styles/style_tornado.dart';
import 'package:auradsp_app/features/visualizer/styles/visualizer_painter_dispatcher.dart';
import 'package:auradsp_app/features/visualizer/styles/visualizer_time_aware.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_drawer.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_hud.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_hud_buttons.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_stage.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_viewport.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';

void main() {
  group('VisualizerConfig & Models', () {
    test('Default configuration invariants', () {
      const cfg = VisualizerConfig();
      expect(cfg.style, VisualizerStyle.bars);
      expect(cfg.colorTheme, VisualizerColorTheme.system);
      expect(cfg.sensitivity, 1.0);
      expect(cfg.decayRate, 0.6);
      expect(cfg.gravity, 1.8);
      expect(cfg.barCount, 32);
      expect(cfg.lineWidth, 1.5);
      expect(cfg.bloom, 0.5);
      expect(cfg.showGrid, isTrue);
      expect(cfg.showPeaks, isTrue);
      expect(cfg.showDbScale, isTrue);
    });

    test('copyWith updates fields immutably', () {
      const cfg = VisualizerConfig();
      final updated = cfg.copyWith(
        style: VisualizerStyle.oscilloscope,
        colorTheme: VisualizerColorTheme.neonCyber,
        sensitivity: 2.5,
        showLyrics: true,
      );

      expect(updated.style, VisualizerStyle.oscilloscope);
      expect(updated.colorTheme, VisualizerColorTheme.neonCyber);
      expect(updated.sensitivity, 2.5);
      expect(updated.showLyrics, isTrue);
      expect(updated.decayRate, 0.6); // unchanged
    });

    test('Display mode tiers and expansion semantics', () {
      expect(VisualizerDisplayMode.restore.isExpanded, isFalse);
      expect(VisualizerDisplayMode.stage.isExpanded, isTrue);
      expect(VisualizerDisplayMode.immersive.isExpanded, isTrue);
      expect(VisualizerDisplayMode.values.map((m) => m.id).toSet(), {
        'restore',
        'stage',
        'immersive',
      });
    });

    test('Palette resolution across themes', () {
      final p = auraDark;
      for (final theme in VisualizerColorTheme.values) {
        final palette = VisualizerPalette.resolve(theme, p);
        expect(palette.gradient.length, greaterThanOrEqualTo(2));
        expect(palette.primary.a, greaterThan(0));
        expect(palette.grid.a, greaterThan(0));
        expect(palette.glow.a, greaterThan(0));
      }
    });

    test('System palettes compare by value across rebuilds', () {
      final first = VisualizerPalette.resolve(
        VisualizerColorTheme.system,
        auraDark,
      );
      final second = VisualizerPalette.resolve(
        VisualizerColorTheme.system,
        auraDark,
      );
      expect(identical(first, second), isFalse);
      expect(first, second);
      expect(first.hashCode, second.hashCode);

      final changedGradient = VisualizerPalette(
        primary: first.primary,
        secondary: first.secondary,
        peak: first.peak,
        grid: first.grid,
        glow: first.glow,
        gradient: [first.gradient.first, const Color(0xFFFF0000)],
      );
      expect(first, isNot(changedGradient));
    });
  });

  group('PeakPhysicsEngine', () {
    test('Updates peak values and respects hold/gravity', () {
      final engine = PeakPhysicsEngine();
      final input = List.filled(32, 0.8);

      final p1 = engine.update(input, targetBands: 32);
      expect(p1.length, 32);
      expect(p1[0], closeTo(0.8, 0.01));

      // Silent input: peaks should hold initially
      final silence = List.filled(32, 0.0);
      var pSilence = p1;
      for (var i = 0; i < 5; i++) {
        pSilence = engine.update(silence, targetBands: 32);
      }
      // Still in hold phase
      expect(pSilence[0], closeTo(0.8, 0.01));

      // After many frames, gravity should pull it down
      for (var i = 0; i < 40; i++) {
        pSilence = engine.update(silence, targetBands: 32);
      }
      expect(pSilence[0], lessThan(0.8));

      // Reset restores to zero
      engine.reset();
      final afterReset = engine.update(silence, targetBands: 32);
      expect(afterReset[0], 0.0);
    });

    test('Resampling between 32 and 64 bands', () {
      final engine = PeakPhysicsEngine();
      final input32 = List.generate(32, (i) => i / 31.0);

      final p64 = engine.update(input32, targetBands: 64);
      expect(p64.length, 64);
      expect(p64.first, 0.0);
      expect(p64.last, 1.0);
    });
  });

  group('WaveformSynthesizer', () {
    test('Synthesizes stereo waveform and Lissajous points', () {
      final synth = WaveformSynthesizer();
      final spectrum = List.generate(32, (i) => 0.5);

      synth.update(
        spectrum,
        levelLDbfs: -6.0,
        levelRDbfs: -6.0,
        sensitivity: 1.0,
      );

      expect(synth.waveL.length, WaveformSynthesizer.pointCount);
      expect(synth.waveR.length, WaveformSynthesizer.pointCount);
      // f60e8353 起利萨如坐标改为交错 Float32List（x,y,x,y…），总长 2 倍点数。
      expect(synth.lissajousXY.length, WaveformSynthesizer.pointCount * 2);

      // Verify bounds
      for (final val in synth.waveL) {
        expect(val, inInclusiveRange(-1.0, 1.0));
      }
      for (var i = 0; i < WaveformSynthesizer.pointCount; i++) {
        expect(synth.lissajousXY[i * 2], inInclusiveRange(-1.5, 1.5));
        expect(synth.lissajousXY[i * 2 + 1], inInclusiveRange(-1.5, 1.5));
      }
    });

    test('Zero output on silence', () {
      final synth = WaveformSynthesizer();
      synth.update([], levelLDbfs: -120.0, levelRDbfs: -120.0);

      expect(synth.waveL.every((v) => v == 0.0), isTrue);
      expect(synth.waveR.every((v) => v == 0.0), isTrue);
    });

    test('High dynamic rock music simulation prevents explosion and clipping distortion', () {
      final synth = WaveformSynthesizer();
      // Simulate extreme sudden peak transient (+6 dBFS, high treble and bass)
      final loudSpectrum = List.generate(32, (i) => 1.5);
      synth.update(
        loudSpectrum,
        levelLDbfs: 6.0,
        levelRDbfs: 6.0,
        sensitivity: 2.0,
      );

      expect(synth.waveL.length, WaveformSynthesizer.pointCount);
      for (final val in synth.waveL) {
        expect(val.isFinite, isTrue);
        expect(val, inInclusiveRange(-1.0, 1.0));
      }
      for (final v in synth.lissajousXY) {
        expect(v.isFinite, isTrue);
      }
    });
  });

  group('Canvas style painters', () {
    test(
      'goniometer scales a quiet trace across the calibrated polar scope',
      () async {
        final points = Float32List(64);
        for (var i = 0; i < 32; i++) {
          final angle = i / 31 * 2 * math.pi;
          points[i * 2] = 0.12 * math.cos(angle);
          points[i * 2 + 1] = 0.08 * math.sin(angle);
        }
        final painter = GoniometerPainter(
          points: points,
          palette: VisualizerPalette.resolve(
            VisualizerColorTheme.neonCyber,
            auraDark,
          ),
          showGrid: false,
          bloom: 0.0,
        );
        final recorder = ui.PictureRecorder();
        painter.paint(Canvas(recorder), const Size(800, 480));
        final picture = recorder.endRecording();
        final image = await picture.toImage(800, 480);
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        var minX = 800;
        var minY = 480;
        var maxX = -1;
        var maxY = -1;
        for (var y = 0; y < 480; y++) {
          for (var x = 0; x < 800; x++) {
            if (data[(y * 800 + x) * 4 + 3] == 0) continue;
            minX = math.min(minX, x);
            minY = math.min(minY, y);
            maxX = math.max(maxX, x);
            maxY = math.max(maxY, y);
          }
        }
        image.dispose();
        picture.dispose();
        expect(maxX - minX, greaterThan(70));
        expect(maxY - minY, greaterThan(40));
      },
    );

    test(
      'New fluid / tornado styles and atmosphere layer paint without errors',
      () {
        final synth = WaveformSynthesizer();
        synth.update(
          List.generate(32, (i) => 0.4 + 0.6 * (i % 5) / 4),
          levelLDbfs: -8.0,
          levelRDbfs: -12.0,
        );
        final bands = List<double>.generate(32, (i) => (i % 7) / 7.0);
        final peaks = List<double>.filled(32, 0.5);
        final palette = VisualizerPalette.resolve(
          VisualizerColorTheme.neonCyber,
          auraDark,
        );

        for (final style in [
          VisualizerStyle.bars,
          VisualizerStyle.oscilloscope,
          VisualizerStyle.goniometer,
          VisualizerStyle.cyberGrid,
          VisualizerStyle.pulseOrb,
          VisualizerStyle.fluidDynamics,
          VisualizerStyle.tornado,
          VisualizerStyle.nebulaFlow,
        ]) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final painter = buildVisualizerPainter(
            style: style,
            config: VisualizerConfig(style: style),
            palette: palette,
            rawBands: bands,
            peaks: peaks,
            waveformSynth: synth,
            time: 12.5,
          );
          if (style == VisualizerStyle.tornado) {
            expect(
              painter,
              isNot(isA<GpuShaderPainter>()),
              reason:
                  'Tornado is a CPU particle flow, not the legacy raymarch.',
            );
          }
          painter.paint(canvas, const Size(800, 480));
          AtmospherePainter(
            bands: bands,
            palette: palette,
            animationTime: 9.2,
          ).paint(canvas, const Size(800, 480));
          recorder.endRecording();
        }
      },
    );

    // APP2-113（2026-12-28）：地形只随 bands 变、不随时间滚动，画笔却实现
    // 着时间协议、留着一个 paint 从不读的 animationTime（写而不读）。
    // 时间协议只给时间驱动风格——视口靠 `is VisualizerTimeAware` 决定是否
    // 逐帧推时间；接了协议却不读，就是这次的死字段。
    test('cyberGrid is data-driven: the dispatcher hands it no time protocol', () {
      final painter = buildVisualizerPainter(
        style: VisualizerStyle.cyberGrid,
        config: const VisualizerConfig(style: VisualizerStyle.cyberGrid),
        palette: VisualizerPalette.resolve(VisualizerColorTheme.neonCyber, auraDark),
        rawBands: List<double>.generate(32, (i) => (i % 7) / 7.0),
        peaks: List<double>.filled(32, 0.5),
        waveformSynth: WaveformSynthesizer(),
        time: 12.5,
      );
      expect(painter, isA<CyberGridPainter>());
      expect(
        painter,
        isNot(isA<VisualizerTimeAware>()),
        reason: 'cyberGrid 的 paint 不读时间；要接时间协议就得真的随时间滚动',
      );
      // 对照：时间驱动风格确实接了协议，上面的否定断言不是因为类型判断失效。
      final pulse = buildVisualizerPainter(
        style: VisualizerStyle.pulseOrb,
        config: const VisualizerConfig(style: VisualizerStyle.pulseOrb),
        palette: VisualizerPalette.resolve(VisualizerColorTheme.neonCyber, auraDark),
        rawBands: List<double>.filled(32, 0.5),
        peaks: List<double>.filled(32, 0.6),
        waveformSynth: WaveformSynthesizer(),
        time: 12.5,
      );
      expect(pulse, isA<VisualizerTimeAware>());
    });
  });

  testWidgets('fluid delegate survives equal palette rebuilds and resize', (
    tester,
  ) async {
    final time = ValueNotifier(0.0);
    final spectrum = ValueNotifier(List<double>.filled(64, 0.4));
    final levelL = ValueNotifier(-8.0);
    final levelR = ValueNotifier(-9.0);
    addTearDown(time.dispose);
    addTearDown(spectrum.dispose);
    addTearDown(levelL.dispose);
    addTearDown(levelR.dispose);
    final peakEngine = PeakPhysicsEngine();
    final synth = WaveformSynthesizer();
    const config = VisualizerConfig(
      style: VisualizerStyle.fluidDynamics,
      showGrid: false,
    );

    Widget viewport(double width, VisualizerPalette palette) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: 300,
            child: VisualizerCanvasViewport(
              time: time,
              spectrum: spectrum,
              levelL: levelL,
              levelR: levelR,
              config: config,
              palette: palette,
              peakEngine: peakEngine,
              waveformSynth: synth,
            ),
          ),
        ),
      ),
    );

    FluidDynamicsPainter mainFluidPainter() {
      for (final widget in tester.widgetList<CustomPaint>(
        find.byType(CustomPaint),
      )) {
        final dynamic painter = widget.painter;
        // 2026-12-08 单层重构：视口统一用 _SingleLayerPainter，主视效挂在
        // `main` 字段（旧实现是 `mainPainter`）。两种都试，避免测试与实现
        // 细节硬绑定。
        try {
          final candidate = painter.main;
          if (candidate is FluidDynamicsPainter) return candidate;
        } on NoSuchMethodError {
          // 不是单层画笔，继续
        }
        try {
          final candidate = painter.mainPainter;
          if (candidate is FluidDynamicsPainter) return candidate;
        } on NoSuchMethodError {
          // 不是复合画笔，继续
        }
      }
      throw StateError('Fluid painter not found');
    }

    final firstPalette = VisualizerPalette.resolve(
      VisualizerColorTheme.system,
      auraDark,
    );
    await tester.pumpWidget(viewport(360, firstPalette));
    final first = mainFluidPainter();

    final rebuiltPalette = VisualizerPalette.resolve(
      VisualizerColorTheme.system,
      auraDark,
    );
    expect(identical(firstPalette, rebuiltPalette), isFalse);
    await tester.pumpWidget(viewport(520, rebuiltPalette));
    expect(mainFluidPainter(), same(first));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('VisualizerConfigDrawer', () {
    for (final locale in const [Locale('zh'), Locale('en'), Locale('ja')]) {
      testWidgets(
        'renders localized drawer with centered footer on ${locale.languageCode}',
        (tester) async {
          tester.view.physicalSize = const Size(380, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            MaterialApp(
              theme: withAuraExtension(ThemeData.dark(), auraDark),
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.centerRight,
                  child: VisualizerConfigDrawer(
                    config: const VisualizerConfig(),
                    onConfigChanged: (_) {},
                    onClose: () {},
                    onResetToDefaults: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 底栏复位按钮水平居中于抽屉
          final drawerRect = tester.getRect(
            find.byType(VisualizerConfigDrawer),
          );
          final resetRect = tester.getRect(find.byType(OutlinedButton));
          expect(resetRect.center.dx, closeTo(drawerRect.center.dx, 1.0));

          // 新风格与主题词条均已本地化
          final l = AppLocalizations.of(
            tester.element(find.byType(VisualizerConfigDrawer)),
          )!;
          expect(find.text(l.visualizerDrawerTitle), findsOneWidget);
          expect(find.text(l.visualizerStyleFluid), findsNothing); // 风格菜单不在抽屉内
          expect(find.text(l.visualizerThemeAuroraGlow), findsOneWidget);
        },
      );
    }
  });

  group('风格运动性（2026-10-31 重做回归）', () {
    const size = Size(420, 260);

    Future<Uint8List> rasterize(CustomPainter painter) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      painter.paint(canvas, size);
      final image = await recorder.endRecording().toImage(
        size.width.toInt(),
        size.height.toInt(),
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    }

    int changedPixels(Uint8List a, Uint8List b) {
      var changed = 0;
      for (var i = 0; i < a.length; i += 4) {
        final dr = (a[i] - b[i]).abs();
        final dg = (a[i + 1] - b[i + 1]).abs();
        final db = (a[i + 2] - b[i + 2]).abs();
        if (dr + dg + db > 12) changed++;
      }
      return changed;
    }

    List<double> bands() =>
        List<double>.generate(32, (i) => 0.45 + 0.3 * (i % 5) / 4);

    test('FluidDynamics：整屏持续流动（两张相隔帧的像素明显不同）', () async {
      final palette = VisualizerPalette.resolve(
        VisualizerColorTheme.neonCyber,
        auraDark,
      );
      var t = 1.0;
      final frames = <Uint8List>[];
      final painter = FluidDynamicsPainter(
        bands: bands(),
        palette: palette,
        bloom: 0.5,
        animationTime: t,
      );
      for (var round = 0; round < 2; round++) {
        for (var i = 0; i < 12; i++) {
          t += 0.016;
          painter.setVisualizerTime(t);
          painter.paint(Canvas(ui.PictureRecorder()), size);
        }
        t += 0.016;
        painter.setVisualizerTime(t);
        frames.add(await rasterize(painter));
      }
      final changed = changedPixels(frames[0], frames[1]);
      expect(changed, greaterThan(500), reason: '流体背景必须整屏在动（当前变化像素=$changed）');
    });

    test('MilkDrop：拓扑缓慢连续旋转（相隔 2 秒仍有明显位移）', () async {
      final palette = VisualizerPalette.resolve(
        VisualizerColorTheme.neonCyber,
        auraDark,
      );
      final preset = MilkdropPreset.builtInPresets.first;
      final a = await rasterize(
        MilkdropPainter(
          preset: preset,
          bands: bands(),
          palette: palette,
          time: 1.0,
          sensitivity: 1.0,
          lineWidth: 1.5,
        ),
      );
      final b = await rasterize(
        MilkdropPainter(
          preset: preset,
          bands: bands(),
          palette: palette,
          time: 3.0,
          sensitivity: 1.0,
          lineWidth: 1.5,
        ),
      );
      expect(
        changedPixels(a, b),
        greaterThan(120),
        reason: 'MilkDrop 必须缓慢持续旋转，而不是静止/跳变',
      );
    });

    test('NebulaFlow：星云重命名与多语言本地化正确', () {
      expect(VisualizerStyle.nebulaFlow.label, 'Nebula');
      final zh = lookupAppLocalizations(const Locale('zh'));
      final en = lookupAppLocalizations(const Locale('en'));
      final ja = lookupAppLocalizations(const Locale('ja'));
      expect(VisualizerStyle.nebulaFlow.labelOf(zh), '星云');
      expect(VisualizerStyle.nebulaFlow.labelOf(en), 'Nebula');
      expect(VisualizerStyle.nebulaFlow.labelOf(ja), '星雲');
    });

    test('Backdrop 基底画笔零错误绘制且边界安全', () {
      // tornado/nebulaFlow 样式本体已由 GPU 着色器路径承担
      // （分发器路由有独立覆盖）；本文件只保留两个样式的静态
      // 基底画笔（viewport 实际在用）的边界安全断言。原
      // ParticleTornadoPainter/NebulaFlowPainter 已于 2026-11-23
      // 作为死代码删除（分发器改道后零生产引用）。
      final palette = VisualizerPalette.resolve(
        VisualizerColorTheme.aurora,
        auraDark,
      );
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);

      final nebula = NebulaBackdropPainter(palette: palette, bloom: 0.5);
      nebula.paint(canvas, Size.zero);
      nebula.paint(canvas, const Size(1920, 1080));

      final tornado = TornadoBackdropPainter(palette: palette, bloom: 0.5);
      tornado.paint(canvas, Size.zero);
      tornado.paint(canvas, const Size(1920, 1080));
    });
  });

  group('VisualizerHud Widget Tests', () {
    testWidgets(
      'Toggles style menu, selects mode, and auto-hides menu when HUD is invisible',
      (tester) async {
        VisualizerStyle currentStyle = VisualizerStyle.bars;
        VisualizerDisplayMode currentMode = VisualizerDisplayMode.restore;
        bool hudVisible = true;

        Widget buildHud() {
          return MaterialApp(
            locale: const Locale('en'),
            theme: withAuraExtension(ThemeData.dark(), auraDark),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  return Stack(
                    children: [
                      Positioned(
                        bottom: 20,
                        left: 0,
                        right: 0,
                        child: VisualizerHud(
                          config: VisualizerConfig(style: currentStyle),
                          displayMode: currentMode,
                          visible: hudVisible,
                          onStyleChanged: (newStyle) {
                            setState(() => currentStyle = newStyle);
                          },
                          onDisplayModeChanged: (newMode) {
                            setState(() => currentMode = newMode);
                          },
                          onToggleLyrics: () {},
                          onOpenDrawer: () {},
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        }

        await tester.pumpWidget(buildHud());
        await tester.pumpAndSettle();

        // Initially, dropdown button is displayed with bars style
        expect(find.byType(VisualizerStyleDropdownButton), findsOneWidget);
        expect(find.byType(VisualizerMenuItem), findsNothing);

        // Tap the dropdown button to open menu
        await tester.tap(find.byType(VisualizerStyleDropdownButton));
        await tester.pumpAndSettle();

        // Menu items are now visible (Native category tab shows all native styles, projectM is in MilkDrop tab)
        expect(
          find.byType(VisualizerMenuItem),
          findsNWidgets(VisualizerStyle.values.length - 1),
        );

        // Tap Oscilloscope item
        final oscilloscopeItem = find.widgetWithText(
          VisualizerMenuItem,
          VisualizerStyle.oscilloscope.label,
        );
        expect(oscilloscopeItem, findsOneWidget);
        await tester.tap(oscilloscopeItem);
        await tester.pumpAndSettle();

        expect(currentStyle, VisualizerStyle.oscilloscope);
        // Menu automatically closes after selection
        expect(find.byType(VisualizerMenuItem), findsNothing);

        // 视图档位单按钮三态循环（还原 → 软件全屏 → 仅视效）：图标随档位变化
        expect(find.byIcon(VisualizerDisplayMode.restore.icon), findsOneWidget);
        await tester.tap(find.byIcon(VisualizerDisplayMode.restore.icon));
        await tester.pumpAndSettle();
        expect(currentMode, VisualizerDisplayMode.stage);
        await tester.tap(find.byIcon(VisualizerDisplayMode.stage.icon));
        await tester.pumpAndSettle();
        expect(currentMode, VisualizerDisplayMode.immersive);
        await tester.tap(find.byIcon(VisualizerDisplayMode.immersive.icon));
        await tester.pumpAndSettle();
        expect(currentMode, VisualizerDisplayMode.restore);

        // Open menu again
        await tester.tap(find.byType(VisualizerStyleDropdownButton));
        await tester.pumpAndSettle();
        expect(
          find.byType(VisualizerMenuItem),
          findsNWidgets(VisualizerStyle.values.length - 1),
        );

        // Make HUD invisible -> menu should automatically close
        hudVisible = false;
        await tester.pumpWidget(buildHud());
        await tester.pumpAndSettle();
        expect(find.byType(VisualizerMenuItem), findsNothing);
      },
    );

    testWidgets('L-29：280dp 矮舞台打开风格菜单不产生 RenderFlex 溢出', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 280);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: VisualizerHud(
                config: const VisualizerConfig(style: VisualizerStyle.bars),
                displayMode: VisualizerDisplayMode.restore,
                visible: true,
                onStyleChanged: (_) {},
                onDisplayModeChanged: (_) {},
                onToggleLyrics: () {},
                onOpenDrawer: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(VisualizerStyleDropdownButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: '矮舞台菜单不得溢出（L-29）');
      expect(find.byType(VisualizerMenuItem), findsWidgets);
    });

    testWidgets('放大档舞台外框边框为透明、无颜色边', (tester) async {
      final spectrum = ValueNotifier<List<double>>(
        List<double>.filled(64, 0.0),
      );
      final levelL = ValueNotifier<double>(-90.0);
      final levelR = ValueNotifier<double>(-90.0);
      addTearDown(spectrum.dispose);
      addTearDown(levelL.dispose);
      addTearDown(levelR.dispose);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: VisualizerStage(
              playing: false,
              spectrum: spectrum,
              levelL: levelL,
              levelR: levelR,
              config: const VisualizerConfig(),
              displayMode: VisualizerDisplayMode.stage,
              onStyleChanged: (_) {},
              onToggleStageMode: () {},
              onDisplayModeChanged: (_) {},
              onToggleLyrics: () {},
              onOpenDrawer: () {},
              emptyText: 'empty',
              active: true,
            ),
          ),
        ),
      );
      await tester.pump();
      final frame = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey('visualizer-stage-frame')),
      );
      final decoration = frame.decoration! as BoxDecoration;
      final border = decoration.border! as Border;
      expect(border.top.color, Colors.transparent);
      expect(border.top.width, 0);
    });

    testWidgets('桌面全屏静止后隐藏鼠标光标，移动后恢复', (tester) async {
      if (!PlatformProfile.supportsWindowManagement) return;
      final spectrum = ValueNotifier<List<double>>(
        List<double>.filled(64, 0.0),
      );
      final levelL = ValueNotifier<double>(-90.0);
      final levelR = ValueNotifier<double>(-90.0);
      addTearDown(spectrum.dispose);
      addTearDown(levelL.dispose);
      addTearDown(levelR.dispose);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: VisualizerStage(
              playing: false,
              spectrum: spectrum,
              levelL: levelL,
              levelR: levelR,
              config: const VisualizerConfig(),
              displayMode: VisualizerDisplayMode.immersive,
              onStyleChanged: (_) {},
              onToggleStageMode: () {},
              onDisplayModeChanged: (_) {},
              onToggleLyrics: () {},
              onOpenDrawer: () {},
              emptyText: 'empty',
              active: true,
            ),
          ),
        ),
      );
      await tester.pump();

      Finder hiddenCursor() => find.byWidgetPredicate(
        (w) => w is MouseRegion && w.cursor == SystemMouseCursors.none,
      );
      expect(hiddenCursor(), findsNothing);

      await tester.pump(const Duration(seconds: 2, milliseconds: 100));
      expect(hiddenCursor(), findsOneWidget, reason: '全屏静止 2s 后隐藏光标');

      final center = tester.getCenter(find.byType(VisualizerStage));
      // 滚轮/点击只唤回 HUD，不得让已隐藏的光标重新出现。
      await tester.sendEventToBinding(
        PointerScrollEvent(position: center, scrollDelta: const Offset(0, -60)),
      );
      await tester.pump();
      expect(hiddenCursor(), findsOneWidget,
          reason: '滚轮唤回底栏不得显示光标');
      await tester.tapAt(center);
      await tester.pump();
      expect(hiddenCursor(), findsOneWidget,
          reason: '点击唤回底栏不得显示光标');

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(center);
      await tester.pump();
      expect(hiddenCursor(), findsNothing, reason: '鼠标移动后恢复光标');
    });
  });

  testWidgets('预设步进按钮为纵向撑满、横向略窄的圆角矩形', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: Center(
            child: VisualizerStepButton(
              icon: Icons.chevron_left_rounded,
              tooltip: 'prev',
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final rect = tester.getRect(find.byType(OutlinedButton));
    expect(rect.height, greaterThan(rect.width), reason: '应为纵向长条矩形');
    expect(rect.height, greaterThanOrEqualTo(32));
    expect(rect.width, lessThan(32));
    final button = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    final shape = button.style?.shape?.resolve(<WidgetState>{});
    expect(shape, isA<RoundedRectangleBorder>());
    final radius = (shape as RoundedRectangleBorder).borderRadius;
    expect(radius, isNot(BorderRadius.circular(999)));
  });
}
