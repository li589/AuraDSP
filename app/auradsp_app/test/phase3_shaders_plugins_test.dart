import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/features/visualizer/controllers/waveform_synthesizer.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_themes.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_types.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';
import 'package:auradsp_app/features/visualizer/plugins/projectm_bridge_contract.dart';
import 'package:auradsp_app/features/visualizer/plugins/projectm_native_bridge.dart';
import 'package:auradsp_app/features/visualizer/shaders/gpu_shader_service.dart';
import 'package:auradsp_app/features/visualizer/styles/style_cyber_grid.dart';
import 'package:auradsp_app/features/visualizer/styles/style_fluid.dart';
import 'package:auradsp_app/features/visualizer/styles/style_goniometer.dart';
import 'package:auradsp_app/features/visualizer/styles/style_gpu_shader.dart';
import 'package:auradsp_app/features/visualizer/styles/style_milkdrop.dart';
import 'package:auradsp_app/features/visualizer/styles/style_oscilloscope.dart';
import 'package:auradsp_app/features/visualizer/styles/style_projectm.dart';
import 'package:auradsp_app/features/visualizer/styles/style_pulse_orb.dart';
import 'package:auradsp_app/features/visualizer/styles/style_spectrum_bars.dart';
import 'package:auradsp_app/features/visualizer/styles/style_tornado.dart';
import 'package:auradsp_app/features/visualizer/styles/visualizer_painter_dispatcher.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_hud.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_hud_buttons.dart';

/// 记录画布：统计 painter 实际发出的绘制命令数。
/// TST2-44：`expect(picture, isNotNull)` 对空画也恒真——
/// endRecording 永远返回 Picture。改为断言真有绘制命令落下。
class _DrawCountingCanvas implements Canvas {
  int drawCalls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName.toString().contains('draw')) drawCalls++;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const testPalette = VisualizerPalette(
    primary: Color(0xFF00E5FF),
    secondary: Color(0xFFFF007F),
    peak: Color(0xFFFFFFFF),
    grid: Color(0x1A00E5FF),
    glow: Color(0x8000E5FF),
    gradient: [Color(0xFF0055FF), Color(0xFF00E5FF)],
  );

  group('Phase 3 GPU Shaders Tests', () {
    test('GpuShaderType asset paths invariant', () {
      expect(GpuShaderType.aurora.assetPath, 'shaders/aurora_wave.frag');
      expect(GpuShaderType.tunnel.assetPath, 'shaders/neon_tunnel.frag');
      expect(GpuShaderType.nebula.assetPath, 'shaders/nebula_flow.frag');
      expect(
        GpuShaderType.harmonicWarp.assetPath,
        'shaders/harmonic_warp.frag',
      );
    });

    test('retired tornado shader is absent from the production catalog', () {
      expect(
        GpuShaderType.values.map((type) => type.assetPath),
        isNot(contains('shaders/particle_tornado.frag')),
      );
    });

    test('VisualizerStyle catalog is exactly the shipped style set', () {
      // TST2-44：values.contains(某枚举值) 构造恒真。钉死完整
      // 目录的 id 序列：增删/改名风格必须有意更新此处与 dispatcher。
      expect(
        VisualizerStyle.values.map((style) => style.id).toList(),
        <String>[
          'bars',
          'oscilloscope',
          'goniometer',
          'cyberGrid',
          'pulseOrb',
          'auroraShader',
          'tunnelShader',
          'harmonicWarp',
          'fluidDynamics',
          'tornado',
          'nebulaFlow',
          'projectM',
        ],
      );
      expect(VisualizerStyle.auroraShader.label, 'Aurora Ribbon');
      expect(VisualizerStyle.tunnelShader.label, 'Neon Tunnel');
      expect(VisualizerStyle.harmonicWarp.label, 'Harmonic Warp');
      // 持久化 id 解析往返 + 旧 id 兼容。
      for (final style in VisualizerStyle.values) {
        expect(VisualizerStyle.fromId(style.id), style);
      }
      expect(VisualizerStyle.fromId('milkDrop'),
          VisualizerStyle.harmonicWarp);
      expect(VisualizerStyle.fromId('mirrorWeave'),
          VisualizerStyle.nebulaFlow);
      expect(VisualizerStyle.fromId('no-such-style'), VisualizerStyle.bars);
    });

    testWidgets('only the requested GPU shader is compiled', (tester) async {
      final loaded = <String>[];
      final service = GpuShaderService.test(loader: (assetPath) async {
        loaded.add(assetPath);
        return FragmentProgram.fromAsset(assetPath);
      });

      await tester.runAsync(() => service.ensureCompiled(GpuShaderType.aurora));

      expect(loaded, [GpuShaderType.aurora.assetPath]);
      expect(
        service.compileStatusFor(GpuShaderType.aurora),
        GpuShaderCompileStatus.compiled,
      );
      expect(
        service.compileStatusFor(GpuShaderType.tunnel),
        GpuShaderCompileStatus.idle,
      );
      expect(service.isReady, isTrue,
          reason: '按需编译口径：任一着色器可用即 isReady');
      service.dispose();
    });

    testWidgets('failed shader retries on next ensureCompiled (APP2-110)',
        (tester) async {
      var loads = 0;
      final service = GpuShaderService.test(loader: (assetPath) async {
        loads++;
        if (loads == 1) throw StateError('transient compile failure');
        return FragmentProgram.fromAsset(assetPath);
      });
      await tester.runAsync(() async {
        expect(await service.ensureCompiled(GpuShaderType.aurora), isFalse);
        expect(
          service.compileStatusFor(GpuShaderType.aurora),
          GpuShaderCompileStatus.failed,
        );
        expect(await service.ensureCompiled(GpuShaderType.aurora), isTrue);
      });
      expect(loads, 2, reason: '失败后再次请求必须重试');
      expect(
        service.compileStatusFor(GpuShaderType.aurora),
        GpuShaderCompileStatus.compiled,
      );
      service.dispose();
    });

    testWidgets('dispose releases cached shaders (APP2-110)', (tester) async {
      final service = GpuShaderService.test(
        loader: FragmentProgram.fromAsset,
      );
      await tester.runAsync(
        () => service.ensureCompiled(GpuShaderType.aurora),
      );
      expect(service.shaderFor(GpuShaderType.aurora), isNotNull);
      service.dispose();
      expect(service.getProgram(GpuShaderType.aurora), isNull);
    });

    test('duplicate shader requests share one in-flight compile', () async {
      final gate = Completer<FragmentProgram>();
      var loads = 0;
      final service = GpuShaderService.test(loader: (_) {
        loads++;
        return gate.future;
      });
      final first = service.ensureCompiled(GpuShaderType.aurora);
      final second = service.ensureCompiled(GpuShaderType.aurora);
      expect(loads, 1);
      gate.completeError(StateError('deterministic compile failure'));
      expect(await first, isFalse);
      expect(await second, isFalse);
    });

    test('GpuShaderPainter draws fallback when shader is uncompiled', () {
      final painter = GpuShaderPainter(
        shaderType: GpuShaderType.aurora,
        bands: List.filled(32, 0.5),
        palette: testPalette,
        time: 1.0,
        sensitivity: 1.0,
      );

      final canvas = _DrawCountingCanvas();
      painter.paint(canvas, const Size(800, 600));
      expect(canvas.drawCalls, greaterThan(0),
          reason: '未编译 shader 的回落路径必须真的画出东西，不得空画');
    });
  });

  group('MilkDrop .milk Preset Parser & Scanner Tests', () {
    const sampleMilkContent = '''
[preset00]
author=Ryan Geiss
decay=0.965
zoom=1.045
wave_mode=2
per_frame_1=wave_r = 0.5 + 0.5*sin(time*1.2);
per_pixel_1=rot = rot + 0.02*sin(rad*3.14);
''';

    test('Parses key-value properties and equation detection', () {
      final preset = MilkdropPreset.parseString(
        'Geiss - Cosmic Warp',
        'C:/presets/cosmic.milk',
        sampleMilkContent,
      );

      expect(preset.name, 'Geiss - Cosmic Warp');
      expect(preset.author, 'Ryan Geiss');
      expect(preset.decay, closeTo(0.965, 0.001));
      expect(preset.zoom, closeTo(1.045, 0.001));
      expect(preset.waveMode, 2);
      expect(preset.hasCustomEquations, isTrue);
    });

    test('Handles empty or corrupt content gracefully', () {
      final preset = MilkdropPreset.parseString('Empty', '', '');
      expect(preset.author, 'Unknown');
      expect(preset.decay, 0.98);
      expect(preset.hasCustomEquations, isFalse);
    });

    test('Has built-in presets provided out-of-the-box', () {
      expect(MilkdropPreset.builtInPresets.length, greaterThanOrEqualTo(3));
      expect(MilkdropPreset.builtInPresets.first.name, isNotEmpty);
    });

    test('async preset file and directory loading preserves parser results', () async {
      final tempDir = Directory.systemTemp.createTempSync('milkdrop_async_');
      try {
        final file = File('${tempDir.path}/async.milk')
          ..writeAsStringSync('decay=0.95\nzoom=1.1\nwave_mode=1');
        final parsed = await MilkdropPreset.parseFileAsync(file.path);
        expect(parsed.decay, closeTo(0.95, 0.001));
        expect(parsed.zoom, closeTo(1.1, 0.001));
        expect(parsed.waveMode, 1);
        MilkdropPreset.remember(parsed);
        expect(MilkdropPreset.lightweight(file.path).decay, closeTo(0.95, 0.001));

        final scanned = await MilkdropPresetScanner.scanDirectoryAsync(tempDir.path);
        expect(scanned, hasLength(1));
        expect(scanned.single.name, 'async');
        expect(File(scanned.single.filePath).existsSync(), isTrue);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('MilkdropPresetScanner discovers .milk files in directory', () {
      final tempDir = Directory.systemTemp.createTempSync('milkdrop_test_');
      try {
        final f1 = File('${tempDir.path}/alpha.milk');
        final f2 = File('${tempDir.path}/beta.milk');
        final f3 = File('${tempDir.path}/notes.txt');

        f1.writeAsStringSync('decay=0.95\nzoom=1.0\nwave_mode=0');
        f2.writeAsStringSync('decay=0.99\nzoom=1.1\nwave_mode=1');
        f3.writeAsStringSync('Ignore this');

        final discovered = MilkdropPresetScanner.scanDirectory(tempDir.path);
        expect(discovered.length, 2);
        final names = discovered.map((e) => e.name).toList();
        expect(names.contains('alpha'), isTrue);
        expect(names.contains('beta'), isTrue);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('MilkdropPainter renders procedural waveModes safely', () {
      for (var mode = 0; mode < 3; mode++) {
        final preset = MilkdropPreset(
          name: 'Mode $mode',
          filePath: '',
          waveMode: mode,
          decay: 0.98,
          zoom: 1.05,
        );
        final painter = MilkdropPainter(
          preset: preset,
          bands: List.filled(32, 0.6),
          palette: testPalette,
          time: 2.5,
          sensitivity: 1.2,
        );

        final canvas = _DrawCountingCanvas();
        painter.paint(canvas, const Size(1280, 720));
        expect(canvas.drawCalls, greaterThan(0),
            reason: 'waveMode $mode 必须真的发出绘制命令，不得空画');
      }
    });
  });

  group('ProjectM Bridge Contract Tests', () {
    test('native initialization awaits off-thread creation', () async {
      final gate = Completer<ProjectMCreateResult>();
      int? requestedWidth;
      final bridge = ProjectMNativeBridge(
        creator: (width, height, fps, active) {
          requestedWidth = width;
          return gate.future;
        },
      );
      addTearDown(bridge.dispose);
      var completed = false;
      final initializing = bridge.initialize(width: 320, height: 180, fps: 30)
          .then((ok) {
        completed = true;
        return ok;
      });
      await Future<void>.delayed(Duration.zero);
      expect(requestedWidth, 320);
      expect(completed, isFalse);
      gate.complete(const (handle: 0, width: 0, height: 0));
      expect(await initializing, isFalse);
    });

    test('concurrent native initialization shares one creation', () async {
      final gate = Completer<ProjectMCreateResult>();
      var creations = 0;
      final bridge = ProjectMNativeBridge(
        creator: (width, height, fps, active) {
          creations++;
          return gate.future;
        },
      );
      addTearDown(bridge.dispose);
      final first = bridge.initialize(width: 320, height: 180, fps: 30);
      final second = bridge.initialize(width: 320, height: 180, fps: 30);
      expect(creations, 1);
      gate.complete(const (handle: 0, width: 0, height: 0));
      expect(await first, isFalse);
      expect(await second, isFalse);
    });

    test('factory returns a bridge that never claims acceleration '
        'before initialization', () async {
      // 工厂是生产侧唯一入口（2026-11-22 N2 统一后）：探针在
      // 无桥库环境回落 Mock，在有桥库环境返回原生桥——两种
      // 结果都必须满足：未 initialize 前 isAvailable=false，
      // 且状态文案不得宣称硬件加速已就绪。
      final bridge = ProjectMBridgeFactory.create();
      expect(bridge, isA<ProjectMBridge>());
      expect(bridge.isAvailable, isFalse);
      expect(bridge.statusDescription, isNot(contains('ready')));
      bridge.dispose();
    });

    test('native bridge initialize result matches availability', () async {
      // W3/W4 口径（2026-11-23）：桥自持 GL 上下文，宿主不再提供
      // 验证器。initialize 的成败只取决于本机是否存在桥库与其
      // GL 平台层——两种环境都必须满足：返回值与 isAvailable
      // 一致（成功即已创建原生实例，失败即保持不可用、不假报）。
      final bridge = ProjectMNativeBridge();
      final ok = await bridge.initialize();
      expect(ok, bridge.isAvailable);
      bridge.dispose();
    });

    test('Mock bridge lifecycle and preset binding', () async {
      final bridge = MockProjectMBridge();

      final initOk = await bridge.initialize(width: 1920, height: 1080);
      expect(initOk, isTrue);

      const preset = MilkdropPreset(
        name: 'Starfield',
        filePath: '/path/starfield.milk',
      );
      final loadOk = bridge.loadPreset(preset);
      expect(loadOk, isTrue);
      expect(bridge.isLoaded, isTrue);
      expect(bridge.currentPreset?.name, 'Starfield');

      expect(isValidProjectMPcm([0.0, 0.0]), isTrue);
      expect(isValidProjectMPcm([1.0, -1.0]), isTrue);
      expect(isValidProjectMPcm(List.filled(4096, 0.0)), isTrue);
      expect(
        isValidProjectMPcm(List.filled(4098, 0.0)),
        isFalse,
        reason: 'more than 2048 stereo frames',
      );
      expect(
        isValidProjectMPcm(List.filled(1025, 0.0)),
        isFalse,
        reason: 'odd interleaved sample count',
      );
      expect(isValidProjectMPcm(List.filled(513, 0.0), channels: 2), isFalse);
      expect(isValidProjectMPcm(List.filled(512, 0.0), channels: 3), isFalse);
      expect(isValidProjectMPcm([1.01, 0.0]), isFalse);
      expect(isValidProjectMPcm([double.nan, 0.0]), isFalse);
      expect(isValidProjectMPcm([double.infinity, 0.0]), isFalse);
      bridge.feedPcm([0.0, 0.0]);
      bridge.feedPcm([1.01, 0.0]);
      bridge.resize(2560, 1440);

      final painter = ProjectMPainter(
        bridge: bridge,
        fallbackPainter: MilkdropPainter(
          preset: MilkdropPreset.builtInPresets.first,
          bands: List.filled(32, 0.5),
          palette: testPalette,
          time: 0.0,
          sensitivity: 1.0,
        ),
      );
      final recorder = PictureRecorder();
      painter.paint(Canvas(recorder), const Size(400, 300));
      final picture = recorder.endRecording();
      final image = await picture.toImage(400, 300);
      final pixels = await image.toByteData();
      expect(pixels, isNotNull);
      expect(pixels!.getUint32(0), isNot(0));
      image.dispose();
      picture.dispose();

      bridge.dispose();
      expect(bridge.isLoaded, isFalse);
    });

    test('VIZ-9: ProjectMPainter paint 路径复用同一 Paint 实例', () async {
      // 造一张真图让 paint 走 drawImageRect 路径（非回落路径）。
      final rec = PictureRecorder();
      Canvas(rec).drawRect(
        const Rect.fromLTWH(0, 0, 4, 4),
        Paint()..color = const Color(0xFF336699),
      );
      final img = await rec.endRecording().toImage(4, 4);
      final painter = ProjectMPainter(
        bridge: _StaticFrameBridge(img),
        fallbackPainter: MilkdropPainter(
          preset: MilkdropPreset.builtInPresets.first,
          bands: List.filled(32, 0.5),
          palette: testPalette,
          time: 0.0,
          sensitivity: 1.0,
        ),
      );
      final before = painter.debugFramePaint;
      for (var i = 0; i < 2; i++) {
        final r = PictureRecorder();
        painter.paint(Canvas(r), const Size(16, 16));
        r.endRecording().dispose();
      }
      expect(
        identical(before, painter.debugFramePaint),
        isTrue,
        reason: 'drawImageRect 的 Paint 必须复用同一实例（零逐帧分配）',
      );
      img.dispose();
    });
  });

  group('VisualizerPainterDispatcher Routing Tests', () {
    test(
      'Routes every VisualizerStyle to its own painter type',
      () {
        // TST2-44：旧版只断言 painter 非空 + picture 非空，
        // dispatcher 全回落同一 fallback 也绿。现逐风格钉死
        // painter 运行时类型（shader 风格另钉 shaderType）。
        final synth = WaveformSynthesizer();
        synth.update(
          List.filled(32, 0.5),
          levelLDbfs: -12.0,
          levelRDbfs: -12.0,
        );

        const config = VisualizerConfig();
        final rawBands = List.filled(32, 0.5);
        final peaks = List.filled(32, 0.6);

        const expectedTypes = <VisualizerStyle, Type>{
          VisualizerStyle.bars: SpectrumBarsPainter,
          VisualizerStyle.oscilloscope: OscilloscopePainter,
          VisualizerStyle.goniometer: GoniometerPainter,
          VisualizerStyle.cyberGrid: CyberGridPainter,
          VisualizerStyle.pulseOrb: PulseOrbPainter,
          VisualizerStyle.auroraShader: GpuShaderPainter,
          VisualizerStyle.tunnelShader: GpuShaderPainter,
          VisualizerStyle.harmonicWarp: GpuShaderPainter,
          VisualizerStyle.fluidDynamics: FluidDynamicsPainter,
          VisualizerStyle.tornado: TornadoParticlePainter,
          VisualizerStyle.nebulaFlow: GpuShaderPainter,
          // 无可用 projectM 桥时回落 MilkdropPainter（诚实口径）。
          VisualizerStyle.projectM: MilkdropPainter,
        };
        const expectedShaders = <VisualizerStyle, GpuShaderType>{
          VisualizerStyle.auroraShader: GpuShaderType.aurora,
          VisualizerStyle.tunnelShader: GpuShaderType.tunnel,
          VisualizerStyle.harmonicWarp: GpuShaderType.harmonicWarp,
          VisualizerStyle.nebulaFlow: GpuShaderType.nebula,
        };
        // 目录与期望表必须同覆盖：新增风格未登记路由即红。
        expect(expectedTypes.keys.toSet(), VisualizerStyle.values.toSet());

        for (final style in VisualizerStyle.values) {
          final painter = buildVisualizerPainter(
            style: style,
            config: config,
            palette: testPalette,
            rawBands: rawBands,
            peaks: peaks,
            waveformSynth: synth,
            time: 1.0,
          );
          expect(painter.runtimeType, expectedTypes[style],
              reason: '$style 必须路由到 ${expectedTypes[style]}，'
                  '实际 ${painter.runtimeType}');
          final shader = expectedShaders[style];
          if (shader != null) {
            expect((painter as GpuShaderPainter).shaderType, shader,
                reason: '$style 必须绑定 $shader');
          }

          // fluid/tornado 首帧等 sprite atlas 异步就绪、合法空画，
          // 其光栅覆盖在各自 regression 测试；其余风格必须真画。
          if (style != VisualizerStyle.fluidDynamics &&
              style != VisualizerStyle.tornado) {
            final canvas = _DrawCountingCanvas();
            painter.paint(canvas, const Size(400, 300));
            expect(canvas.drawCalls, greaterThan(0),
                reason: '$style 的 painter 不得空画');
          }
        }
      },
    );
  });

  group('ProjectM Bridge Honesty & Categorized HUD Tests', () {
    test('ProjectMBridge contracts honestly declare native vs mock status', () {
      final mock = MockProjectMBridge();
      expect(mock.isNative, isFalse);
      expect(mock.isAvailable, isFalse);
      expect(mock.statusDescription, contains('Procedural simulation'));

      final native = ProjectMNativeBridge();
      expect(native.isNative, isTrue);
      expect(native.isAvailable, isFalse);
      // 未初始化不得自称硬件加速（诚实口径）：状态须明示未初始化，
      // 'libprojectM hardware accelerated' 只在 isAvailable 后出现。
      expect(native.statusDescription, contains('not initialized'));
      expect(native.statusDescription, isNot(contains('hardware accelerated')));
    });

    testWidgets(
      'VisualizerHud categorized tabs switch between Native and MilkDrop presets',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        VisualizerStyle currentStyle = VisualizerStyle.bars;
        MilkdropPreset? selectedPreset;

        await tester.pumpWidget(
          MaterialApp(
            theme: withAuraExtension(ThemeData.dark(), auraDark),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Stack(
                children: [
                  VisualizerHud(
                    config: VisualizerConfig(style: currentStyle),
                    displayMode: VisualizerDisplayMode.restore,
                    visible: true,
                    onStyleChanged: (s) => currentStyle = s,
                    onDisplayModeChanged: (_) {},
                    onToggleLyrics: () {},
                    onOpenDrawer: () {},
                    milkdropPresets: MilkdropPreset.builtInPresets,
                    onSelectMilkdropPreset: (p) => selectedPreset = p,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap HUD dropdown button to open menu
        await tester.tap(find.byType(VisualizerStyleDropdownButton));
        await tester.pumpAndSettle();

        // Check category tabs exist
        expect(find.byType(CategoryTabButton), findsNWidgets(2));
        expect(
          find.byType(VisualizerMenuItem),
          findsNWidgets(VisualizerStyle.values.length - 1),
        );

        // Switch to MilkDrop tab
        final milkdropTab = find.widgetWithText(
          CategoryTabButton,
          'MilkDrop 预设',
        );
        expect(milkdropTab, findsOneWidget);
        await tester.tap(milkdropTab);
        await tester.pumpAndSettle();

        // 2026-12-04（用户裁定）：MilkDrop 预设区不再显示引擎状态徽标
        // （「内置着色器拓扑模拟」），预设列表直接呈现。
        expect(find.text('内置着色器拓扑模拟'), findsNothing);

        // 2026-12-06：MilkDrop 页改为二级列表——先列分类，点进去才见预设。
        expect(find.byType(MilkdropCategoryMenuItem), findsWidgets);
        await tester.tap(find.byType(MilkdropCategoryMenuItem).first);
        await tester.pumpAndSettle();
        expect(find.byType(MilkdropPresetMenuItem), findsWidgets);

        // Select preset
        final firstPreset = find.byType(MilkdropPresetMenuItem).first;
        await tester.tap(firstPreset);
        await tester.pumpAndSettle();

        expect(
          currentStyle,
          VisualizerStyle.bars,
          reason:
              'selection already writes style and path; no stale second write',
        );
        expect(selectedPreset, isNotNull);
        expect(
          MilkdropPreset.builtInPresets
              .map((preset) => preset.name)
              .contains(selectedPreset!.name),
          isTrue,
          reason: '选中的必须是内置预设之一，实际 ${selectedPreset!.name}',
        );
      },
    );
  });
}

/// VIZ-9 用：currentFrame 恒为指定静态帧的桥。
/// （Image 须带 ui 前缀：本文件同时 import material，其 Image
/// 是 widget 类，与 dart:ui 的 Image 撞名。）
class _StaticFrameBridge extends MockProjectMBridge {
  _StaticFrameBridge(this._img);

  final ui.Image _img;

  @override
  ui.Image? get currentFrame => _img;
}
