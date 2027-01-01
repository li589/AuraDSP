import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/debug/debug_trace.dart';
import '../../../core/design.dart';
import '../../../core/ui_helpers.dart' show l10nOf;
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
import '../styles/visualizer_sprite_atlas.dart';
import '../styles/visualizer_painter_dispatcher.dart';
import '../styles/visualizer_static_grid.dart';
import '../styles/visualizer_time_aware.dart';
import '../plugins/projectm_bridge_contract.dart';
import '../plugins/milkdrop_builtins.dart';
import '../plugins/milkdrop_preset.dart';
import 'visualizer_db_scale.dart';

/// 单层合成画笔（2026-12-08 第三轮内存修复）。
///
/// 把「风格基底 backdrop → 氛围 → 网格 → 主视效」四类内容在**同一个
/// paint 调用**里按顺序画完，整个视口只保留**一个** CustomPaint。
///
/// 为什么必须合并：实测把风格按层数排列后，内存与层数严格线性相关——
///
/// | 风格 | CustomPaint 层数 | WorkingSet |
/// |---|---|---|
/// | 流体动力学 | 1 | 约 370 MB |
/// | 极光/霓虹隧道/极坐标谐波 | 1 | 500–530 MB |
/// | 龙卷风/星云流 | 2（backdrop + 主） | 770–810 MB |
/// | 赛博网格/脉冲星云 | 2（氛围 + 主） | 1000–1400 MB |
/// | 频谱柱/示波器/相位仪 | 3（网格 + 氛围 + 主） | 1300–1900 MB |
///
/// 每多一层 `CustomPaint` 就多一个 `RenderCustomPaint`，Impeller 为其建立
/// 独立的绘制目标并反复重建，代价约 300–400 MB（一张 2042×1294 的 MSAA 4×
/// surface 是 40 MB，多份轮转即达数百 MB）。此前按「静态/氛围/主视效」拆三层
/// 的思路方向反了：拆分层数对**光栅缓存**有利，但对 Impeller 的离屏目标是
/// 净负担。合并后视觉输出完全等价（绘制顺序不变），层数恒为 1。
///
/// 注意：这里不再依赖任何 RepaintBoundary。视口内零 boundary、单层画笔是
/// 2026-12-08 三轮实测后的最终定论。
class _SingleLayerPainter extends CustomPainter {
  /// 风格自带基底（龙卷风暗场 / 星云渐晕），首先绘制。
  final CustomPainter? backdrop;

  /// 星点与光晕氛围层，独立时间轴（10 Hz 节流）。
  final CustomPainter? ambience;

  /// 矢量网格（频谱 dB / 示波器分度 / 相位仪极坐标）。
  final CustomPainter? grid;

  /// 主视效画笔。
  final CustomPainter main;

  /// 主视效的时间轴（数据驱动风格为 null）。
  final ValueListenable<double>? mainTime;
  final ValueListenable<double> ambienceTime;

  _SingleLayerPainter({
    required this.main,
    required this.ambienceTime,
    this.mainTime,
    this.backdrop,
    this.ambience,
    this.grid,
  }) : super(
         // 两个时间轴任一 tick 都触发本层重绘；主视效若不自带 repaint
         // 也要靠 mainPainter 自身变化驱动。
         repaint: mainTime == null
             ? Listenable.merge([ambienceTime, main])
             : Listenable.merge([ambienceTime, mainTime, main]),
       );

  @override
  void paint(Canvas canvas, Size size) {
    // 绘制顺序与拆分前的三层完全一致：底 → 顶。
    final b = backdrop;
    if (b != null) b.paint(canvas, size);

    final a = ambience;
    if (a != null) {
      final t = ambienceTime.value;
      if (a is VisualizerTimeAware) {
        (a as VisualizerTimeAware).setVisualizerTime(t);
      }
      a.paint(canvas, size);
    }

    final g = grid;
    if (g != null) g.paint(canvas, size);

    final mt = mainTime;
    if (mt != null && main is VisualizerTimeAware) {
      (main as VisualizerTimeAware).setVisualizerTime(mt.value);
    }
    main.paint(canvas, size);
  }

  @override
  // APP2-112: 数据驱动风格靠 spectrum 重建新 painter 推进帧，
  // delegate 身份不变时旧判定恒 false，只剩 10Hz 氛围轴顺带重绘。
  bool shouldRepaint(covariant _SingleLayerPainter oldDelegate) => true;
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

  /// 时间驱动风格的单层画笔缓存：主视效由时间轴 30Hz 驱动，频谱帧到达时
  /// 若 delegate/基底/氛围/网格均未变化，复用同一 painter 实例即可避免
  /// 频谱帧额外触发一次整屏重绘（旧实现每帧新建 painter + shouldRepaint
  /// 恒真，30Hz 时间轴与 20Hz 频谱叠加成 ~50Hz 重绘）。数据驱动风格仍
  /// 每帧新建 painter 以推进帧。
  _SingleLayerPainter? _cachedSingleLayerPainter;
  CustomPainter? _cachedMain;
  CustomPainter? _cachedBackdrop;
  CustomPainter? _cachedAmbience;
  CustomPainter? _cachedGrid;
  ValueListenable<double>? _cachedMainTime;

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

  late Listenable _paintListenable;

  @override
  void initState() {
    super.initState();
    _ambienceTime.value = widget.time.value;
    widget.time.addListener(_onTime);
    _paintListenable = Listenable.merge(
      [widget.spectrum, VisualizerSpriteAtlas.instance],
    );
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
    if (!identical(oldWidget.spectrum, widget.spectrum)) {
      _paintListenable = Listenable.merge(
        [widget.spectrum, VisualizerSpriteAtlas.instance],
      );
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

  /// 已加载预设的落盘文件低频复核倒计时（33ms tick 约 2s 一次）。
  /// 快路径不再每 tick 做 resolveFilePath + existsSync，但仍保留运行中
  /// 文件被删后的自愈窗口。
  int _pmPresetRecheckCountdown = 0;

  /// 本次实际交给原生层的真实文件路径（与配置里的持久化值可能
  /// 不同：可移植引用解析后、或存量死路径愈合后的落点）。
  String? _pmEffectivePath;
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
              _pmEffectivePath = null;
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
      _pmEffectivePath = null;
      return;
    }
    // 已确认加载且配置路径未变：直接返回，避免 33ms tick 每帧做
    // resolveFilePath + File.existsSync 同步文件系统检查。
    final currentController = _pmPresetSelection;
    final currentSelection = currentController?.selection.value;
    final loadedEffective = _pmEffectivePath;
    if (path == _pmLoadedPath &&
        currentController != null &&
        loadedEffective != null &&
        currentSelection?.requestedPath == loadedEffective &&
        currentSelection?.status == PresetSelectionStatus.ready &&
        currentController.confirmedPath == loadedEffective) {
      if (_pmPresetRecheckCountdown > 0) {
        _pmPresetRecheckCountdown--;
        return;
      }
      _pmPresetRecheckCountdown = 60;
      if (File(loadedEffective).existsSync()) return;
    }
    // 内置预设先解析落盘路径（桥只接真实文件）；尚未落盘时本
    // tick 跳过且不记失败（落盘在页面 init 时已触发，稍后自愈）。
    final resolved = MilkdropPreset.resolveFilePath(path);
    if (resolved == path && MilkdropPreset.isBuiltinPath(path)) {
      _pmPresetSelection?.clear();
      unawaited(MilkdropBuiltinStaging.ensureStaged());
      return;
    }
    // 存量路径自愈（加载侧）：解析出的文件不存在、且路径形态能
    // 确认是内置脚本的旧绝对路径时（典型：旧版存下的 AppImage
    // 临时挂载目录路径），按相对尾段在当前落盘根重新解析；解析
    // 不到就安静跳过（不 select、不记失败），绝不拿死路径去撞
    // 原生层报 -3。页面库扫描完成后会把配置回写成可移植引用，
    // 此后走正常解析路径。无法确认是内置形态的路径（用户文件等）
    // 维持原行为：照常交给桥判定成败。
    var effective = resolved;
    if (!MilkdropPreset.isBuiltinPath(effective) &&
        !File(effective).existsSync()) {
      final rel = MilkdropPreset.builtinRelTail(effective);
      if (rel != null) {
        final healed = MilkdropPreset.resolveFilePath('builtin:$rel');
        if (!MilkdropPreset.isBuiltinPath(healed) &&
            File(healed).existsSync()) {
          effective = healed;
        } else {
          _pmPresetSelection?.clear();
          _pmLoadedPath = null;
          _pmEffectivePath = null;
          return;
        }
      }
    }
    if (path == _pmLoadedPath &&
        currentController != null &&
        currentSelection?.requestedPath == effective &&
        currentSelection?.status == PresetSelectionStatus.ready &&
        currentController.confirmedPath == effective) {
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
    _pmEffectivePath = effective;
    controller.select(MilkdropPreset(name: effective, filePath: effective));
  }

  void _onPmPresetSelection() {
    final state = _pmPresetSelection?.selection.value;
    if (state == null) return;
    _pmSelectionState.value = state;
    if (state.status != PresetSelectionStatus.ready) return;
    final requested = widget.config.milkdropPresetPath;
    if (requested == null || requested.isEmpty) return;
    if (MilkdropPreset.resolveFilePath(requested) == state.requestedPath ||
        state.requestedPath == _pmEffectivePath) {
      // This is the only write point: request acceptance alone never marks a
      // preset loaded; native current-path readback must confirm it first.
      // _pmEffectivePath covers the healed case (stale persisted path
      // re-resolved to the current builtin file for this launch).
      _pmLoadedPath = requested;
    }
  }

  void _disposePresetSelection() {
    _pmLoadedPath = null;
    _pmEffectivePath = null;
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
    // 外层只跟随 projectM 预设选择状态（错误横幅，低频）；频谱帧只驱动
    // 内层 CustomPaint 重建，Padding/Row/Column/FreqAxis/DbScale 等静态
    // 布局不再以 20–30Hz 逐帧重建（旧审计 P2-11）。
    return ValueListenableBuilder<PresetSelection>(
      valueListenable: _pmSelectionState,
      builder: (context, selection, _) {
        final paintLayer = ListenableBuilder(
          listenable: _paintListenable,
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

            // 单层绘制（2026-12-08 第三轮修复）：
            // 基底 backdrop → 氛围 → 网格 → 主视效 全部在同一个 paint 里按序画完，
            // 整个视口**只有一个 CustomPaint**。
            //
            // 三轮实测的结论演进：
            //   1. 动态层挂 RepaintBoundary → 1450MB（每层一张 40MB MSAA target）
            //   2. 拆三层、去 boundary     → 频谱/示波器/相位仪反升至 1.5GB
            //   3. 合并为单层              → 本轮目标
            // 数据规律：内存与 CustomPaint 层数严格线性相关，每多一层 +300~400MB
            //（流体 1 层 370MB / 龙卷风 2 层 770MB / 频谱 3 层 1500MB）。
            // 说明 Impeller 会为每个 RenderCustomPaint 建立并反复重建离屏目标。
            // 因此正确方向不是"分层缓存"，而是"合并成一层、零 boundary"。
            // 原 LayoutBuilder 未使用 constraints，只是每帧多一层布局；
            // CustomPaint 自身按父约束铺满，直接返回即可。
            final mainTime = delegate is VisualizerTimeAware
                ? widget.time
                : null;
            final cached = _cachedSingleLayerPainter;
            final _SingleLayerPainter painter;
            if (mainTime != null &&
                cached != null &&
                identical(_cachedMain, delegate) &&
                identical(_cachedBackdrop, backdropPainter) &&
                identical(_cachedAmbience, ambiencePainter) &&
                identical(_cachedGrid, gridPainter) &&
                identical(_cachedMainTime, mainTime)) {
              painter = cached;
            } else {
              painter = _SingleLayerPainter(
                main: delegate,
                mainTime: mainTime,
                ambienceTime: _ambienceTime,
                backdrop: backdropPainter,
                ambience: ambiencePainter,
                grid: gridPainter,
              );
              if (mainTime != null) {
                _cachedSingleLayerPainter = painter;
                _cachedMain = delegate;
                _cachedBackdrop = backdropPainter;
                _cachedAmbience = ambiencePainter;
                _cachedGrid = gridPainter;
                _cachedMainTime = mainTime;
              } else {
                _cachedSingleLayerPainter = null;
                _cachedMain = null;
                _cachedBackdrop = null;
                _cachedAmbience = null;
                _cachedGrid = null;
                _cachedMainTime = null;
              }
            }
            return CustomPaint(
              painter: painter,
              child: const SizedBox.expand(),
            );
          },
        );

        Widget body;
        if (widget.config.style == VisualizerStyle.bars) {
          // A-08：窄屏右侧纵轴刻度不再用桌面级 24+12+28 边距压榨频谱宽度。
          final compact = MediaQuery.sizeOf(context).width < 600;
          body = Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? AuraSpace.md : AuraSpace.xl,
              compact ? AuraSpace.md : AuraSpace.lg,
              compact ? AuraSpace.sm : AuraSpace.xl,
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
                  SizedBox(width: compact ? AuraSpace.xs : AuraSpace.md),
                  const VisualizerDbScale(),
                ],
              ],
            ),
          );
        } else {
          body = paintLayer;
        }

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
                              // 原生层错误原文（如 Native preset load
                              // failed (-3)）只进 DebugTrace，不直接
                              // 给用户看；横幅统一用友好文案。
                              l10nOf(context).visualizerPresetLoadFailed,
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
        // 直接替换视效画笔，不再用 AnimatedSwitcher 交叉淡出：
        // 快速连续切换风格时旧内容会多份堆叠在 Stack 中继续绘制全屏
        // CustomPaint，造成 GPU/内存积压，随后切左侧页面明显卡顿。
        return KeyedSubtree(
          key: ValueKey(widget.config.style),
          child: content,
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
          Text(emptyText, style: captionOf(p), textAlign: TextAlign.center),
          const SizedBox(height: 6),
          // UX-VIZ-23：空占位给下一步引导，不只报状态。
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              l10nOf(context).vizNoAudioHint,
              style: captionOf(p),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
