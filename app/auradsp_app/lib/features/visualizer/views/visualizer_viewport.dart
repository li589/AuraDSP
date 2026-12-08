import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/debug/debug_trace.dart';
import '../../../core/design.dart';
import '../../../core/nav.dart';
import '../../../core/state.dart';
import '../../../core/theme.dart';
import '../../../ui/widgets.dart' show FreqAxis;
import '../../visualizer_page.dart';
import '../controllers/cava_feature_engine.dart';
import '../controllers/peak_physics_engine.dart';
import '../controllers/waveform_synthesizer.dart';
import '../models/visualizer_themes.dart';
import '../models/visualizer_types.dart';
import '../styles/style_atmosphere.dart';
import '../styles/style_nebula_flow.dart';
import '../styles/style_fluid.dart';
import '../styles/style_tornado.dart';
import '../styles/visualizer_painter_dispatcher.dart';
import '../styles/visualizer_static_grid.dart';
import '../styles/visualizer_time_aware.dart';
import '../plugins/projectm_bridge_contract.dart';
import '../plugins/milkdrop_builtins.dart';
import '../plugins/milkdrop_preset.dart';
import 'visualizer_db_scale.dart';

/// 画笔包装：数据驱动风格（频谱柱/示波器/相位仪）不挂时间监听，
/// 只在频谱帧重建时重绘（~20fps）；时间驱动风格（脉动星云/赛博网络/
/// 流体/龙卷风/MilkDrop/GPU 着色器）挂时间轴，由视口缓存同一份画笔实例。
///
/// 2026-10-31 内存优化：旧实现每帧 `build(time)` 新建一个画笔，Path /
/// Paint / Shader 等 Skia 原生对象只能等 GC finalizer 回收；在核显上还会
/// 让光栅线程落后、GPU 表面排队（实测可视化页可涨到 2GB+）。
/// 动态层画笔：只承载随时间/频谱变化的主视效（频谱柱、波形、粒子等）。
///
/// 2026-11-06（P2-1）：静态内容（网格基底 + 风格 backdrop）上移到
/// [_StaticGridLayerPainter] 的独立缓存层；它和氛围层（[_AmbienceLayerPainter]）
/// 都在**另一个** RepaintBoundary 之外/之内分层存在，因此光栅缓存与动态层互不影响。
///
/// 2026-12-08：动态层不再自挂 `RepaintBoundary`/`willChange`——见
/// [VisualizerCanvasViewport] 内 paintLayer 处的修复说明（Impeller 会为
/// 每个 boundary 建 MSAA 离屏 surface，每帧全变时形成 40MB 级 churn）。
class _CompositeVisualizerPainter extends CustomPainter {
  final CustomPainter mainPainter;
  final ValueListenable<double>? mainTime;

  _CompositeVisualizerPainter({required this.mainPainter, this.mainTime})
    : super(
        repaint: mainTime == null
            ? mainPainter
            : Listenable.merge([mainTime, mainPainter]),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final mt = mainTime;
    final mp = mainPainter;
    if (mt != null && mp is VisualizerTimeAware) {
      (mp as VisualizerTimeAware).setVisualizerTime(mt.value);
    }
    mp.paint(canvas, size);
  }

  @override
  bool shouldRepaint(covariant _CompositeVisualizerPainter oldDelegate) {
    if (oldDelegate.mainPainter != mainPainter) return true;
    return mainTime == null;
  }
}

/// 静态层画笔：风格基底（矢量网格 + 自带 backdrop）。
///
/// 2026-12-08 拆分：此类**只承载真静态内容**（网格 / 龙卷风暗场 / 星云渐晕）。
/// 这些内容只随「风格 / 调色板 / 画布尺寸」变化，与时间轴无关，因此这一层
/// 允许光栅缓存长期驻留——Impeller 的 MSAA 离屏 surface（2042×1294 4× 约
/// 40MB）可以稳定复用，不会反复申请释放。
///
/// 此前它与 [AtmospherePainter]（10Hz 时间驱动）**混在同一层**，并且
/// `super(repaint: ambienceTime)` 让整层每 100ms 重绘一次：静态网格每次都被
/// 拖着重画，surface 无法长期驻留。实测表现为有氛围层的风格（频谱柱/示波器/
/// 相位仪/赛博网格/脉冲星云）比无氛围层的风格（极光/极坐标谐波/流体/霓虹隧道）
/// 多占 300–400MB。
///
/// 氛围层改为独立子树，见 [VisualizerCanvasViewport] 的 paintLayer 结构。
class _StaticGridLayerPainter extends CustomPainter {
  final CustomPainter? grid;

  /// 风格自带的静态基底（如龙卷风的暗场/渐晕）。
  final CustomPainter? backdrop;

  const _StaticGridLayerPainter({this.grid, this.backdrop});

  @override
  void paint(Canvas canvas, Size size) {
    final b = backdrop;
    if (b != null) b.paint(canvas, size);
    final g = grid;
    if (g != null) g.paint(canvas, size);
  }

  @override
  bool shouldRepaint(covariant _StaticGridLayerPainter oldDelegate) =>
      oldDelegate.grid != grid || oldDelegate.backdrop != backdrop;
}

/// 氛围层画笔：星点漂移 / 光晕呼吸等时间驱动内容（10 Hz 节流）。
/// 单独成层是因为它每帧都变，不能连累同层的静态网格。
class _AmbienceLayerPainter extends CustomPainter {
  final CustomPainter ambience;
  final ValueListenable<double> ambienceTime;

  _AmbienceLayerPainter({required this.ambience, required this.ambienceTime})
    : super(repaint: ambienceTime);

  @override
  void paint(Canvas canvas, Size size) {
    final a = ambience;
    if (a is VisualizerTimeAware) {
      (a as VisualizerTimeAware).setVisualizerTime(ambienceTime.value);
    }
    a.paint(canvas, size);
  }

  @override
  bool shouldRepaint(covariant _AmbienceLayerPainter oldDelegate) =>
      oldDelegate.ambience != ambience ||
      oldDelegate.ambienceTime != ambienceTime;
}

/// 视效主舞台活跃渲染画布视口
class VisualizerCanvasViewport extends StatefulWidget {
  final ValueListenable<double> time;
  final ValueListenable<List<double>> spectrum;
  final ValueListenable<double> levelL;
  final ValueListenable<double> levelR;
  final ValueListenable<List<double>>? projectmPcm;
  final ProjectMBridge? projectMBridge;
  final VisualizerConfig config;
  final VisualizerPalette palette;
  final Color? backgroundColor;
  final PeakPhysicsEngine peakEngine;
  final WaveformSynthesizer waveformSynth;

  const VisualizerCanvasViewport({
    super.key,
    required this.time,
    required this.spectrum,
    required this.levelL,
    required this.levelR,
    this.projectmPcm,
    this.projectMBridge,
    required this.config,
    required this.palette,
    this.backgroundColor,
    required this.peakEngine,
    required this.waveformSynth,
  });

  @override
  State<VisualizerCanvasViewport> createState() =>
      _VisualizerCanvasViewportState();
}

class _VisualizerCanvasViewportState extends State<VisualizerCanvasViewport> {
  CustomPainter? _delegate;
  Object? _delegateKey;

  CustomPainter? _ambience;
  Object? _ambienceKey;

  /// 静态网格画笔墨迹只在风格/调色板变化时重建，配合独立缓存层永不逐帧重绘。
  CustomPainter? _gridPainter;
  Object? _gridKey;

  /// 风格自带静态基底（龙卷风暗场/地面辉光/中轴光柱）。
  CustomPainter? _backdrop;
  Object? _backdropKey;

  /// 氛围层时间轴：独立的 ~10fps 节流通知。星点漂移/光晕呼吸本就是慢动作，
  /// 10 Hz 更新在 30 Hz 主画布上肉眼不可分辨，且零 GPU 离屏纹理分配。
  final ValueNotifier<double> _ambienceTime = ValueNotifier<double>(0.0);

  /// CAVA 音频特征引擎 (对数分频、感知加权、重力平滑与 AGC 动态灵敏度)
  final CavaFeatureEngine _cavaEngine = CavaFeatureEngine();

  @override
  void initState() {
    super.initState();
    _ambienceTime.value = widget.time.value;
    widget.time.addListener(_onTime);
    _syncProjectmSession();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final page = context.findAncestorWidgetOfExactType<VisualizerPage>();
    _bindProjectmModel(page?.model);
    _syncProjectmSession();
  }

  @override
  void didUpdateWidget(VisualizerCanvasViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.time != widget.time) {
      oldWidget.time.removeListener(_onTime);
      widget.time.addListener(_onTime);
    }
    if (!identical(oldWidget.projectMBridge, widget.projectMBridge)) {
      _setProjectmActive(false, bridge: oldWidget.projectMBridge);
      _disposePresetSelection();
      _pmLoadedPath = null;
      _pmInitInFlight = false;
      _pmInitFailedAt = null;
    }
    _syncProjectmSession();
  }

  // ------------------------------------------------------------------
  // [W4] projectM 原生会话驱动（2026-11-23 接线轮）
  //
  // 激活三条件缺一不可：风格为 projectM、桥为原生桥、有真实 PCM。
  // PCM availability (updated 2026-11-24): the local pipeline taps the
  // engine handle directly; ASIO Client mode taps the bridge instead
  // (ab_pcm_read → auradsp_pcm_read inside the DAW process, W5). Both
  // publish pcmSource='engine'. APO (audiodg) and virtual ASIO have no
  // PCM by construction, so they keep falling back to procedural
  // rendering — never feed synthesized or zero-filled audio here.
  Timer? _pmTimer;
  AppModel? _projectmModel;
  bool _pmInitInFlight = false;
  DateTime? _pmInitFailedAt;
  String? _pmLoadedPath;
  ProjectMPresetSelectionController? _pmPresetSelection;
  final ValueNotifier<PresetSelection> _pmSelectionState =
      ValueNotifier<PresetSelection>(const PresetSelection());
  List<double>? _pmLastFed;
  String? _pmLoggedPcmSource;
  final List<double> _synthPcmBuffer = List<double>.filled(
    WaveformSynthesizer.pointCount * 2,
    0.0,
  );

  List<double> _synthesizePcmFromWaveform() {
    // 2026-12-08：改用合成器的连续 PCM 时间轴，而不是直接复制屏幕波形。
    //
    // 旧实现把 waveL/waveR（单周期空间快照）整块当 PCM 喂给 projectM。
    // 那是一个"横向姿态曲线"，首尾只是视觉上相接，作为音频流每帧重复
    // 播放会呈现为一段固定波形在循环——用户实报的"原始波形动画一直在
    // 循环放"正是这个。fillPcm 沿独立时间轴连续推进，块间相位无缝。
    widget.waveformSynth.fillPcm(
      _synthPcmBuffer,
      WaveformSynthesizer.pointCount,
    );
    return _synthPcmBuffer;
  }

  void _bindProjectmModel(AppModel? model) {
    if (identical(_projectmModel, model)) return;
    final previous = _projectmModel;
    previous?.visiblePage.removeListener(_syncProjectmSession);
    previous?.removeListener(_syncProjectmSession);
    previous?.window.visibleListenable.removeListener(_syncProjectmSession);
    _projectmModel = model;
    model?.visiblePage.addListener(_syncProjectmSession);
    model?.addListener(_syncProjectmSession);
    model?.window.visibleListenable.addListener(_syncProjectmSession);
  }

  bool get _projectmShouldRun {
    final model = _projectmModel;
    final bridge = widget.projectMBridge;
    return mounted &&
        model != null &&
        model.visiblePage.value == AppPage.visualizer &&
        model.window.isVisible &&
        model.liveSpectrum &&
        widget.config.style == VisualizerStyle.projectM &&
        bridge != null &&
        bridge.isNative;
  }

  void _setProjectmActive(bool active, {ProjectMBridge? bridge}) {
    final controller = bridge ?? widget.projectMBridge;
    if (controller is ProjectMActivityController) {
      (controller as ProjectMActivityController).setActive(active);
    }
  }

  void _syncProjectmSession() {
    if (!_projectmShouldRun) {
      _setProjectmActive(false);
      _pmTimer?.cancel();
      _pmTimer = null;
      _disposePresetSelection();
      return;
    }
    _setProjectmActive(true);
    _pmTimer ??= Timer.periodic(
      const Duration(milliseconds: 33),
      (_) => _pmTick(),
    );
  }

  void _pmTick() {
    if (!_projectmShouldRun) {
      _syncProjectmSession();
      return;
    }
    final bridge = widget.projectMBridge!;
    if (!bridge.isAvailable) {
      final failedAt = _pmInitFailedAt;
      if (_pmInitInFlight ||
          (failedAt != null &&
              DateTime.now().difference(failedAt) <
                  const Duration(seconds: 5))) {
        return;
      }
      _pmInitInFlight = true;
      bridge
          .initialize(width: 640, height: 360, fps: 30)
          .then(
            (ok) {
              if (!mounted || !identical(widget.projectMBridge, bridge)) return;
              _pmInitInFlight = false;
              if (!_projectmShouldRun) return;
              if (!ok) {
                _pmInitFailedAt = DateTime.now();
                return;
              }
              // A fresh native instance holds its default preset; any
              // previously recorded load belongs to the old instance.
              _pmLoadedPath = null;
              _pmPresetSelection?.reset();
              _setProjectmActive(true, bridge: bridge);
              _pmLoadCurrentPreset();
            },
            onError: (Object error, StackTrace stack) {
              _pmInitInFlight = false;
              if (mounted && identical(widget.projectMBridge, bridge)) {
                _pmInitFailedAt = DateTime.now();
              }
            },
          );
      return;
    }
    _pmLoadCurrentPreset();

    // PCM 供给：优先使用底层真实 PCM 快照；当无真实 PCM 时（如虚拟 ASIO、APO 等
    // 跨进程/无抽头驱动模式），以 WaveformSynthesizer 合成的平滑波形自动兜底，
    // 保证在任何底层驱动/声卡模式下 MilkDrop 预设皆可完整接线渲染。
    final realPcm = widget.projectmPcm?.value;
    List<double>? effectivePcm;
    if (realPcm != null && realPcm.isNotEmpty) {
      effectivePcm = realPcm;
      if (_pmLoggedPcmSource != 'real') {
        _pmLoggedPcmSource = 'real';
        DebugTrace.instance.log(
          'projectm',
          'pcm.source=real frames=${realPcm.length ~/ 2}',
        );
      }
      if (!identical(effectivePcm, _pmLastFed)) {
        _pmLastFed = effectivePcm;
        bridge.feedPcm(effectivePcm);
      }
    } else {
      final hasAudio =
          (widget.levelL.value > -89.0 || widget.levelR.value > -89.0) ||
          (widget.spectrum.value.isNotEmpty &&
              widget.spectrum.value.any((b) => b > 0.001));
      if (hasAudio) {
        effectivePcm = _synthesizePcmFromWaveform();
        if (_pmLoggedPcmSource != 'synthetic') {
          _pmLoggedPcmSource = 'synthetic';
          DebugTrace.instance.log(
            'projectm',
            'pcm.source=synthetic frames=${effectivePcm.length ~/ 2}',
          );
        }
        bridge.feedPcm(effectivePcm);
        _pmLastFed = null; // 合成 PCM 每帧内容变化，避免相同引用短路
      } else if (_pmLastFed != null) {
        if (_pmLoggedPcmSource != 'silence') {
          _pmLoggedPcmSource = 'silence';
          DebugTrace.instance.log('projectm', 'pcm.source=silence');
        }
        // 音频转为静音时向 projectM 泵送一帧归零缓冲，使波形平滑归平，避免上一帧驻留
        _synthPcmBuffer.fillRange(0, _synthPcmBuffer.length, 0.0);
        bridge.feedPcm(_synthPcmBuffer);
        _pmLastFed = null;
      }
    }
    bridge.renderFrame();
  }

  void _pmLoadCurrentPreset() {
    final bridge = widget.projectMBridge;
    if (bridge == null || !bridge.isAvailable) return;
    final path = widget.config.milkdropPresetPath;
    if (path == null || path.isEmpty) {
      _pmPresetSelection?.clear();
      _pmLoadedPath = null;
      return;
    }
    // 内置预设先解析落盘路径（桥只接真实文件）；尚未落盘时本
    // tick 跳过且不记失败（落盘在页面 init 时已触发，稍后自愈）。
    final resolved = MilkdropPreset.resolveFilePath(path);
    if (resolved == path && MilkdropPreset.isBuiltinPath(path)) {
      _pmPresetSelection?.clear();
      unawaited(MilkdropBuiltinStaging.ensureStaged());
      return;
    }
    final currentController = _pmPresetSelection;
    final currentSelection = currentController?.selection.value;
    if (path == _pmLoadedPath &&
        currentController != null &&
        currentSelection?.requestedPath == resolved &&
        currentSelection?.status == PresetSelectionStatus.ready &&
        currentController.confirmedPath == resolved) {
      return;
    }
    var controller = currentController;
    if (controller == null || !identical(controller.bridge, bridge)) {
      _disposePresetSelection();
      controller = ProjectMPresetSelectionController(bridge);
      controller.selection.addListener(_onPmPresetSelection);
      _pmPresetSelection = controller;
      _pmSelectionState.value = const PresetSelection();
      _pmLoadedPath = null;
    }
    // The native parser owns preset file IO and metadata parsing. Passing a
    // lightweight path reference keeps the 33 ms tick nonblocking; the
    // procedural fallback painter still parses metadata separately if needed.
    controller.select(MilkdropPreset(name: resolved, filePath: resolved));
  }

  void _onPmPresetSelection() {
    final state = _pmPresetSelection?.selection.value;
    if (state == null) return;
    _pmSelectionState.value = state;
    if (state.status != PresetSelectionStatus.ready) return;
    final requested = widget.config.milkdropPresetPath;
    if (requested == null || requested.isEmpty) return;
    if (MilkdropPreset.resolveFilePath(requested) == state.requestedPath) {
      // This is the only write point: request acceptance alone never marks a
      // preset loaded; native current-path readback must confirm it first.
      _pmLoadedPath = requested;
    }
  }

  void _disposePresetSelection() {
    _pmLoadedPath = null;
    final controller = _pmPresetSelection;
    if (controller == null) return;
    controller.selection.removeListener(_onPmPresetSelection);
    controller.dispose();
    _pmPresetSelection = null;
    _pmSelectionState.value = const PresetSelection();
  }

  @override
  void dispose() {
    _disposeDelegates();
    _bindProjectmModel(null);
    _setProjectmActive(false);
    _pmTimer?.cancel();
    _pmTimer = null;
    _disposePresetSelection();
    _pmSelectionState.dispose();
    widget.time.removeListener(_onTime);
    _ambienceTime.dispose();
    super.dispose();
  }

  void _onTime() {
    if (widget.time.value - _ambienceTime.value >= _ambiencePeriod) {
      _ambienceTime.value = widget.time.value;
    }
  }

  /// 氛围层刷新周期：10 Hz。全屏径向渐变与微尘从「每帧一次」降为「每 100 ms 一次」。
  static const double _ambiencePeriod = 0.1;

  bool _usesAmbience(VisualizerStyle style) => switch (style) {
    // 自带完整背景构图（光晕/地面雾气）的风格不再叠加星尘氛围层，避免双层噪点
    VisualizerStyle.auroraShader ||
    VisualizerStyle.tunnelShader ||
    VisualizerStyle.harmonicWarp ||
    VisualizerStyle.fluidDynamics ||
    VisualizerStyle.tornado ||
    VisualizerStyle.nebulaFlow ||
    VisualizerStyle.projectM => false,
    _ => true,
  };

  void _disposeDelegates() {
    _delegate = null;
  }

  /// 仅在「风格/配置/调色板/数据缓冲身份」变化时重建画笔；常规频谱帧
  /// 只触发重绘（数据列表是原地复用的，画笔持有同一引用即可看到新值）。
  CustomPainter _delegateFor(
    List<double> renderedBands,
    List<double> peaks, {
    required bool separateGrid,
  }) {
    final key = (
      widget.config,
      widget.palette,
      widget.backgroundColor,
      renderedBands,
      peaks,
      separateGrid,
      widget.projectMBridge,
      widget.projectMBridge?.currentPreset,
    );
    if (_delegate == null || _delegateKey != key) {
      final existing = _delegate;
      if (existing is TornadoParticlePainter &&
          widget.config.style == VisualizerStyle.tornado) {
        existing.updateConfiguration(
          bands: renderedBands,
          palette: widget.palette,
          bloom: widget.config.bloom,
          sensitivity: widget.config.sensitivity,
        );
        _delegateKey = key;
        return existing;
      }
      if (existing is FluidDynamicsPainter &&
          widget.config.style == VisualizerStyle.fluidDynamics) {
        // VIZ-1（2026-11-30 增量审查）：与 tornado 同口径复用画笔，
        // 保住流场。此前只有 tornado 有此分支，fluid 每次 config
        // 变化都新建画笔+新 _FluidField，视觉「重启」且逐 tick
        // 约 2MB 分配 churn。
        existing.updateConfiguration(
          bands: renderedBands,
          palette: widget.palette,
          bloom: widget.config.bloom,
          backgroundColor: widget.backgroundColor,
        );
        _delegateKey = key;
        return existing;
      }
      _delegateKey = key;
      _delegate = buildVisualizerPainter(
        style: widget.config.style,
        config: widget.config,
        palette: widget.palette,
        backgroundColor: widget.backgroundColor,
        rawBands: renderedBands,
        peaks: peaks,
        waveformSynth: widget.waveformSynth,
        time: widget.time.value,
        showGrid: separateGrid ? false : null,
        projectMBridge: widget.projectMBridge,
      );
    }
    return _delegate!;
  }

  /// 静态网格画笔：`showGrid` 打开且该风格网格不随时间变化时，交给独立缓存层。
  CustomPainter? _gridFor() {
    if (!widget.config.showGrid ||
        !StaticGridPainter.supports(widget.config.style)) {
      return null;
    }
    final key = (widget.config.style, widget.palette);
    if (_gridPainter == null || _gridKey != key) {
      _gridKey = key;
      _gridPainter = StaticGridPainter(
        style: widget.config.style,
        palette: widget.palette,
      );
    }
    return _gridPainter;
  }

  /// 每风格静态基底：龙卷风与星云流各自带一层可烘焙的暗场/渐晕。
  CustomPainter? _backdropFor() {
    final style = widget.config.style;
    if (style != VisualizerStyle.tornado &&
        style != VisualizerStyle.nebulaFlow) {
      return null;
    }
    final key = (widget.palette, widget.config.bloom, style);
    if (_backdrop == null || _backdropKey != key) {
      _backdropKey = key;
      _backdrop = style == VisualizerStyle.tornado
          ? TornadoBackdropPainter(
              palette: widget.palette,
              bloom: widget.config.bloom,
            )
          : NebulaBackdropPainter(
              palette: widget.palette,
              bloom: widget.config.bloom,
            );
    }
    return _backdrop;
  }

  CustomPainter _ambienceFor(List<double> renderedBands) {
    final key = (widget.palette, widget.config.bloom, renderedBands);
    if (_ambience == null || _ambienceKey != key) {
      _ambienceKey = key;
      _ambience = AtmospherePainter(
        bands: renderedBands,
        palette: widget.palette,
        animationTime: widget.time.value,
        intensity: 0.55 + widget.config.bloom * 0.45,
      );
    }
    return _ambience!;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.spectrum, _pmSelectionState]),
      builder: (context, _) {
        final rawBands = widget.spectrum.value;
        _cavaEngine.configure(barCount: widget.config.barCount);
        final cavaBands = _cavaEngine.process(
          rawBands,
          manualSensitivity: widget.config.sensitivity,
        );

        final peaks = widget.peakEngine.update(
          cavaBands,
          targetBands: widget.config.barCount,
          sensitivity: 1.0,
          gravity: widget.config.gravity,
          decay: widget.config.decayRate,
        );

        widget.waveformSynth.update(
          cavaBands,
          levelLDbfs: widget.levelL.value,
          levelRDbfs: widget.levelR.value,
          sensitivity: widget.config.sensitivity,
        );

        final renderedBands = widget.peakEngine.renderedBands.isNotEmpty
            ? widget.peakEngine.renderedBands
            : cavaBands;

        final gridPainter = _gridFor();
        final delegate = _delegateFor(
          renderedBands,
          peaks,
          separateGrid: gridPainter != null,
        );
        final bool usesAmbience = _usesAmbience(widget.config.style);
        final ambiencePainter = usesAmbience
            ? _ambienceFor(renderedBands)
            : null;
        final backdropPainter = _backdropFor();

        final bool hasGridLayer =
            gridPainter != null || backdropPainter != null;
        final bool hasAmbienceLayer = usesAmbience;

        // 三层分工（2026-12-08，顺序即绘制顺序：底 → 顶）：
        //   1) 网格/基底层：真静态（仅风格/调色板/尺寸变化）
        //   2) 氛围层：10Hz 时间驱动
        //   3) 主视效层：每帧全变
        //
        // 2026-12-08 二次实测修正：本层不再套 RepaintBoundary。
        // 拆分后实测频谱柱/示波器/相位仪反而升到 1.5GB——恰好是
        // `StaticGridPainter.supports()` 返回 true 的三个风格。原因是这三个
        // 的网格只是几条 drawRawPoints 线条，却因为 boundary 而让 Impeller
        // 为整层建 2042×1294 的 MSAA 4× 离屏 surface（约 40MB），
        // 画六条线付出一张全屏 target 的代价。去掉 boundary 后这些线随主
        // 视效层一起直绘，零额外 surface。
        //
        // 若将来某个风格真的需要"画一次、长期复用"的重静态内容（例如烘焙位图），
        // 正确做法是把它烘成 Image 并直接 drawImage，而不是靠 RepaintBoundary
        // 让引擎反复维护一张全屏离屏目标。
        final paintLayer = LayoutBuilder(
          builder: (context, constraints) {
            return Stack(
              fit: StackFit.expand,
              children: [
                if (hasGridLayer)
                  CustomPaint(
                    painter: _StaticGridLayerPainter(
                      grid: gridPainter,
                      backdrop: backdropPainter,
                    ),
                    child: const SizedBox.expand(),
                  ),
                if (hasAmbienceLayer)
                  CustomPaint(
                    painter: _AmbienceLayerPainter(
                      ambience: ambiencePainter!,
                      ambienceTime: _ambienceTime,
                    ),
                    child: const SizedBox.expand(),
                  ),
                CustomPaint(
                  painter: _CompositeVisualizerPainter(
                    mainPainter: delegate,
                    mainTime: delegate is VisualizerTimeAware
                        ? widget.time
                        : null,
                  ),
                  child: const SizedBox.expand(),
                ),
              ],
            );
          },
        );

        Widget body;
        if (widget.config.style == VisualizerStyle.bars) {
          body = Padding(
            padding: const EdgeInsets.fromLTRB(
              AuraSpace.xl,
              AuraSpace.lg,
              AuraSpace.xl,
              AuraSpace.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: paintLayer),
                      if (widget.config.showGrid) ...[
                        const SizedBox(height: AuraSpace.sm),
                        const FreqAxis(),
                      ],
                    ],
                  ),
                ),
                if (widget.config.showDbScale) ...[
                  const SizedBox(width: AuraSpace.md),
                  const VisualizerDbScale(),
                ],
              ],
            ),
          );
        } else {
          body = paintLayer;
        }

        final selection = _pmSelectionState.value;
        final requested = widget.config.milkdropPresetPath;
        final matchesRequest =
            requested != null &&
            requested.isNotEmpty &&
            MilkdropPreset.resolveFilePath(requested) ==
                selection.requestedPath;
        final failed =
            matchesRequest &&
            (selection.status == PresetSelectionStatus.failed ||
                selection.status == PresetSelectionStatus.timedOut);
        final error = selection.error;
        Widget content = body;
        if (failed && error != null) {
          final scheme = Theme.of(context).colorScheme;
          content = Stack(
            fit: StackFit.expand,
            children: [
              body,
              Positioned(
                top: AuraSpace.md,
                left: AuraSpace.md,
                right: AuraSpace.md,
                child: IgnorePointer(
                  child: Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AuraSpace.md,
                        vertical: AuraSpace.sm,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.errorContainer,
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        border: Border.all(color: scheme.error),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline, color: scheme.error),
                          const SizedBox(width: AuraSpace.sm),
                          Expanded(
                            child: Text(
                              error,
                              style: TextStyle(color: scheme.onErrorContainer),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        // 视效风格切换过渡动效：280ms 交叉平滑淡入淡出，彻底消除突变跳跃感
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            fit: StackFit.expand,
            children: [...previousChildren, ?currentChild],
          ),
          child: KeyedSubtree(
            key: ValueKey(widget.config.style),
            child: content,
          ),
        );
      },
    );
  }
}

/// 音频静音或停止时的待机占位视图
class VisualizerIdlePlaceholder extends StatelessWidget {
  final String emptyText;

  const VisualizerIdlePlaceholder({super.key, required this.emptyText});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.graphic_eq_outlined, size: 40, color: p.textDim),
          const SizedBox(height: AuraSpace.md),
          Text(emptyText, style: captionOf(p)),
        ],
      ),
    );
  }
}
