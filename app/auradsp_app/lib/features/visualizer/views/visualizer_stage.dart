import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../core/design.dart';
import '../../../core/theme.dart';
import '../../../core/ui_helpers.dart';
import '../../../platform/adapters.dart';
import '../../../platform/platform_profile.dart';
import '../controllers/peak_physics_engine.dart';
import '../controllers/waveform_synthesizer.dart';
import '../lyrics/services/media_sync_service.dart';
import '../lyrics/views/lyric_view.dart';
import '../models/visualizer_themes.dart';
import '../models/visualizer_types.dart';
import '../plugins/milkdrop_preset.dart';
import '../plugins/projectm_bridge_contract.dart';
import 'visualizer_hud.dart';
import 'visualizer_viewport.dart';

/// 可视化核心舞台（支持多视效引擎切换、鼠标隐退交互、三档全屏沉浸）
class VisualizerStage extends StatefulWidget {
  final bool playing;
  final ValueListenable<List<double>> spectrum;
  final ValueListenable<double> levelL;
  final ValueListenable<double> levelR;
  final ValueListenable<List<double>>? projectmPcm;
  final ProjectMBridge? projectMBridge;
  final VisualizerConfig config;
  final VisualizerDisplayMode displayMode;
  final ValueChanged<VisualizerStyle> onStyleChanged;
  final VoidCallback onToggleStageMode;
  final ValueChanged<VisualizerDisplayMode> onDisplayModeChanged;
  final VoidCallback onToggleLyrics;
  final VoidCallback onOpenDrawer;
  final VoidCallback? onOpenLocalLrc;
  final VoidCallback? onPickMilkdropFile;
  final VoidCallback? onPickMilkdropFolder;
  final List<MilkdropPreset>? milkdropPresets;
  final ValueChanged<MilkdropPreset>? onSelectMilkdropPreset;

  /// 上一个 / 下一个预设（2026-12-16）：MilkDrop 页跨分类循环，
  /// 原生页在 VisualizerStyle 内循环，**不跨库**。
  final VoidCallback? onPrevPreset;
  final VoidCallback? onNextPreset;
  final MediaSyncService? mediaSync;

  /// 底栏模式菜单开合（页面级真相，UX-VIZ-01/02/08）。
  final ValueListenable<bool>? menuOpenListenable;
  final ValueChanged<bool>? onMenuOpenChanged;
  final String emptyText;
  final bool active;

  const VisualizerStage({
    super.key,
    required this.playing,
    required this.spectrum,
    required this.levelL,
    required this.levelR,
    this.projectmPcm,
    this.projectMBridge,
    required this.config,
    this.displayMode = VisualizerDisplayMode.restore,
    required this.onStyleChanged,
    required this.onToggleStageMode,
    required this.onDisplayModeChanged,
    required this.onToggleLyrics,
    required this.onOpenDrawer,
    this.onOpenLocalLrc,
    this.onPickMilkdropFile,
    this.onPickMilkdropFolder,
    this.milkdropPresets,
    this.onSelectMilkdropPreset,
    this.onPrevPreset,
    this.onNextPreset,
    this.mediaSync,
    this.menuOpenListenable,
    this.onMenuOpenChanged,
    required this.emptyText,
    required this.active,
  });

  @override
  State<VisualizerStage> createState() => _VisualizerStageState();
}

class _VisualizerStageState extends State<VisualizerStage> {
  final PeakPhysicsEngine _peakEngine = PeakPhysicsEngine();
  final WaveformSynthesizer _waveformSynth = WaveformSynthesizer();

  Timer? _timelineTimer;
  Timer? _hudHideTimer;
  bool _hudVisible = true;

  /// 桌面全屏（软件全屏/仅视效）下鼠标静止后自动隐藏光标。
  Timer? _cursorHideTimer;
  bool _cursorHidden = false;
  static const Duration _cursorHideDelay = Duration(seconds: 2);

  /// 菜单开合镜像：打开期间暂停底栏自动隐退（UX-VIZ-02），
  /// 舞台空白点击先关菜单（UX-VIZ-08）。
  bool _menuOpen = false;

  /// 歌词层外层监听器缓存：避免每次 stage 重建都新建 Listenable.merge
  /// 并重挂监听（旧审计 P2-7）。activeLineIndex 单独下沉到 LyricView，
  /// 行切换不再重建整层渐变/头部。
  Listenable? _lyricsListenable;
  MediaSyncService? _lyricsListenableSync;

  /// 动画时间轴（秒）。必须是可监听量：父级 build 只在播放态/配置变化时
  /// 执行，若把裸 double 传进视口，时间会被冻结在最后一次 build 的数值
  /// （2026-10-31 审查发现的“背景不动/旋转跳变”根因）。
  final ValueNotifier<double> _time = ValueNotifier<double>(0.0);

  /// P0-1 静默门控：频谱能量与电平都低于门限并持续 [_silenceHold] 后判定
  /// 为“无声”，停掉时间轴——可见但无声的舞台不再产帧。门限 −60 dBFS /
  /// 0.001 归一化频谱（刻度见 VisualizerPeakReadout：peak*60−60 即 dBFS）。
  static const double _audibleLevelDb = -60.0;
  static const double _audibleBandPeak = 0.001;
  static const Duration _silenceHold = Duration(seconds: 2);
  bool _audible = false;
  Timer? _silenceTimer;

  /// 帧流停摆看守（r57 P3）：最近一帧到达时刻 + 看守计时器。
  /// 衰减只在新帧到达时推进；帧流戛然而止时由看守补零帧驱动
  /// 衰减（见 _ensureStallWatchdog）。
  Timer? _stallTimer;
  DateTime? _lastFrameAt;

  /// 窗口可见性：最小化/托盘隐藏时与 `active` 一样参与时间轴门控。
  /// 隔离层（setVizSuspended）只停了 `viz` 事件推送，UI 侧此前仍会按
  /// 30 Hz 空转，两者必须一起停。
  bool _windowVisible = PlatformAdapters.instance.window.isVisible;

  /// 门控后的频谱代理：静默期不再向下游转发，数据驱动样式也不会因
  /// 零值帧重建/重绘。
  late final ValueNotifier<List<double>> _gatedSpectrum =
      ValueNotifier<List<double>>(widget.spectrum.value);

  @override
  void initState() {
    super.initState();
    widget.spectrum.addListener(_onSpectrumFrame);
    PlatformAdapters.instance.window.visibleListenable.addListener(
      _onWindowVisibility,
    );
    // 默认静止：只有收到真实有声帧后时间轴才启动。
    _syncTimeline();
    _menuOpen = widget.menuOpenListenable?.value ?? false;
    widget.menuOpenListenable?.addListener(_onMenuOpenChanged);
    _startHudTimer();
    _syncCursorAutoHide();
  }

  void _onMenuOpenChanged() {
    final open = widget.menuOpenListenable?.value ?? false;
    if (open == _menuOpen) return;
    _menuOpen = open;
    if (open) {
      // 菜单打开期间底栏不隐退：触屏读列表没有 hover 续命。
      _hudHideTimer?.cancel();
      _hudHideTimer = null;
      if (!_hudVisible && mounted) setState(() => _hudVisible = true);
    } else {
      _startHudTimer();
    }
    if (mounted) setState(() {});
  }

  void _closeMenu() => widget.onMenuOpenChanged?.call(false);

  /// 产帧节奏：固定 30 Hz 时间轴驱动，不再跟着 vsync 空跑。
  /// 旧实现用 AnimationController.repeat() + 每两帧推进一次，在 60 Hz 屏上
  /// 时间轴约 30 Hz，但在 144 Hz 屏上变成约 72 Hz（时间轴 2.3 倍速），
  /// 且 UI/Raster 线程按刷新率空转。改为按时间轴节奏定时产帧后，
  /// 任意刷新率下都稳定在 ~30 Hz。
  static const Duration _timelinePeriod = Duration(milliseconds: 33);
  static const double _timelineStep = 0.032;

  void _onTimelineTick() {
    if (!widget.active || !widget.playing || !_audible || !_windowVisible) {
      return;
    }
    _time.value += _timelineStep;
  }

  void _onWindowVisibility() {
    final visible = PlatformAdapters.instance.window.isVisible;
    if (visible == _windowVisible) return;
    _windowVisible = visible;
    _syncTimeline();
    _syncCursorAutoHide();
  }

  /// 时间轴启停的唯一入口：四者同时成立才产帧（页面可见、窗口可见、
  /// 引擎在播放、真实能量未静默）。
  void _syncTimeline() {
    final shouldRun =
        widget.active && widget.playing && _audible && _windowVisible;
    if (shouldRun) {
      _timelineTimer ??= Timer.periodic(_timelinePeriod, (_) {
        _onTimelineTick();
      });
    } else {
      _timelineTimer?.cancel();
      _timelineTimer = null;
    }
  }

  /// 频谱帧到达：用真实能量判定有声/静默（不改变 `viz` 事件本身，
  /// 只决定 UI 侧是否消费）。
  void _onSpectrumFrame() {
    if (!widget.active || !widget.playing) return;
    _lastFrameAt = DateTime.now();
    final bands = widget.spectrum.value;
    var peak = 0.0;
    for (final v in bands) {
      if (v > peak) peak = v;
    }
    final level = math.max(widget.levelL.value, widget.levelR.value);
    if (level > _audibleLevelDb || peak > _audibleBandPeak) {
      _markAudible();
    } else {
      _markSilenced();
    }
  }

  /// 有声帧：立即开闸（首个有声帧不等待防抖）。
  void _markAudible() {
    _silenceTimer?.cancel();
    _silenceTimer = null;
    _audible = true;
    _gatedSpectrum.value = widget.spectrum.value;
    _ensureStallWatchdog();
    _syncTimeline();
  }

  /// 帧流停摆看守（r57 P3）：频谱物理衰减只在新帧到达时推进
  /// （viewport 在 spectrum 通知里调 PeakPhysicsEngine.update）。
  /// 链路停止/模式拆除/viz 挂起会让帧流**戛然而止**——连静默帧都
  /// 不再来，_markSilenced 的迟滞计时器无从武装，柱体与峰帽便冻
  /// 在最后一张有声帧上（业主实报「可视化页频谱偶尔落不下去」，
  /// 是否发生取决于停声方式）。看守在帧龄超限时本地补零帧、走
  /// 同一条衰减路径，全部落定后自停并关闸；帧流正常时仅查帧龄。
  void _ensureStallWatchdog() {
    _stallTimer ??= Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted) return;
      final last = _lastFrameAt;
      if (last == null) return;
      if (DateTime.now().difference(last) < const Duration(milliseconds: 250)) {
        return;
      }
      if (_peakSettled()) {
        _stallTimer?.cancel();
        _stallTimer = null;
        if (_audible) {
          _audible = false;
          _syncTimeline();
        }
        return;
      }
      final n = _peakEngine.renderedBands.length;
      _gatedSpectrum.value = List<double>.filled(n == 0 ? 32 : n, 0.0);
    });
  }

  bool _peakSettled() {
    for (final v in _peakEngine.renderedBands) {
      if (v > 0.001) return false;
    }
    for (final v in _peakEngine.peaks) {
      if (v > 0.001) return false;
    }
    return true;
  }

  /// 静默帧：连续静默满 [_silenceHold] 才停，避免句间停顿/轻音误判。
  /// 若静默期间不再有新帧，Timer 到期同样会停，不依赖后续通知。
  void _markSilenced() {
    if (!_audible) {
      _syncTimeline();
      return;
    }
    // 迟滞窗口内继续转发静默帧，让柱体/峰值自然衰减到底再冻结，
    // 而不是停在最后一张有声帧上。
    _gatedSpectrum.value = widget.spectrum.value;
    _silenceTimer ??= Timer(_silenceHold, () {
      _silenceTimer = null;
      if (!mounted || !widget.active || !widget.playing) return;
      _audible = false;
      _syncTimeline();
    });
  }

  @override
  void didUpdateWidget(VisualizerStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 切页过渡（2026-12-14）：页面在 IndexedStack 里保活，切走再回来本组件
    // 不会重建，_hudVisible 与自动隐藏计时都维持离开时的状态。这会造成两种
    // 观感问题：
    //   * 离开时底栏可见、3s 计时在后台走完 → 切回瞬间底栏已经消失，
    //     像是"闪了一下"；
    //   * 离开时正在进行节流窗口 → 切回后的第一次滚动被误判为重复事件。
    // 因此离开时清掉计时并复位节流时间戳（不隐藏底栏，保留用户离开时的
    // 状态），回来时重开 3s 计时，让底栏有完整的可见窗口。
    if (oldWidget.active && !widget.active) {
      // 离开页面：停掉计时。否则它在后台走完，切回瞬间底栏已消失，
      // 看起来像"闪了一下"。
      _hudHideTimer?.cancel();
      _hudHideTimer = null;
    } else if (!oldWidget.active && widget.active) {
      // 回到页面：重开完整的 3s 可见窗口。
      _startHudTimer();
    }
    if (oldWidget.displayMode != widget.displayMode ||
        oldWidget.active != widget.active) {
      _syncCursorAutoHide();
    }
    if (oldWidget.spectrum != widget.spectrum) {
      oldWidget.spectrum.removeListener(_onSpectrumFrame);
      widget.spectrum.addListener(_onSpectrumFrame);
      _gatedSpectrum.value = widget.spectrum.value;
    }
    if (oldWidget.mediaSync != widget.mediaSync) {
      _lyricsListenable = null;
      _lyricsListenableSync = null;
    }
    final shouldRun = widget.active && widget.playing;
    final wasRunning = oldWidget.active && oldWidget.playing;
    if (shouldRun != wasRunning) {
      if (!shouldRun) {
        // 暂停/切页/无媒体：立刻关闸，不等待迟滞。
        _silenceTimer?.cancel();
        _silenceTimer = null;
        _stallTimer?.cancel();
        _stallTimer = null;
        _audible = false;
      }
      _syncTimeline();
    }
    if (widget.playing != oldWidget.playing) {
      _syncHudWithPlayback();
    }
  }

  @override
  void dispose() {
    widget.menuOpenListenable?.removeListener(_onMenuOpenChanged);
    _hudHideTimer?.cancel();
    _cursorHideTimer?.cancel();
    _timelineTimer?.cancel();
    _silenceTimer?.cancel();
    _stallTimer?.cancel();
    widget.spectrum.removeListener(_onSpectrumFrame);
    PlatformAdapters.instance.window.visibleListenable.removeListener(
      _onWindowVisibility,
    );
    _gatedSpectrum.dispose();
    _time.dispose();
    super.dispose();
  }

  /// 唤回底栏并重置自动隐藏计时。
  ///
  /// 幂等设计（2026-12-14，替代早期含糊的「节流」写法）：
  /// 本方法会被多个来源在同一帧内重复调用——一次滚轮里
  /// ScrollNotification 与 onPointerSignal 都会到达，触屏拖动会连续
  /// 派发 ScrollUpdate，鼠标移动则高频触发 onHover。
  ///
  /// 关键在于两件事分开处理，不再用时间窗去吞事件：
  ///   * **计时器必须每次重置**。早期实现把节流窗内的调用直接 return，
  ///     结果是「用户还在滚，3s 到了底栏照样隐退」——这才是真正的闪烁
  ///     形态。现在无条件续命。
  ///   * **只在状态真正翻转时 setState**。底栏已可见时重复调用不带任何
  ///     重建，因此高频事件不会引入额外帧，也不会产生明暗跳变。
  ///
  /// 光标显示与底栏唤回解耦（2026-12-27 用户裁定）：只有鼠标自身移动
  /// （[showCursor] 为 true，来自 MouseRegion.onHover）才恢复光标；滚轮、
  /// 点击、歌词自动滚动等只唤回底栏，不得让已隐藏的光标重新出现。
  ///
  /// Timer 的 cancel+新建在 Dart 里是廉价操作，且每帧至多几次，
  /// 不需要额外节流；可靠性优先于这点开销。
  void _onUserPointerActivity({bool showCursor = false}) {
    if (showCursor) _showCursor();
    if (!_hudVisible) {
      _startHudTimer();
      if (mounted) setState(() => _hudVisible = true);
      return;
    }
    // 已可见：只续命，不重建。
    _startHudTimer();
  }

  bool get _shouldAutoHideCursor =>
      widget.active &&
      widget.displayMode.isExpanded &&
      PlatformProfile.supportsWindowManagement &&
      _windowVisible;

  void _scheduleCursorHide() {
    _cursorHideTimer?.cancel();
    _cursorHideTimer = null;
    if (!_shouldAutoHideCursor) return;
    _cursorHideTimer = Timer(_cursorHideDelay, () {
      if (!mounted || !_shouldAutoHideCursor) return;
      if (!_cursorHidden) setState(() => _cursorHidden = true);
    });
  }

  void _showCursor() {
    if (_cursorHidden && mounted) setState(() => _cursorHidden = false);
    _scheduleCursorHide();
  }

  void _syncCursorAutoHide() {
    if (!_shouldAutoHideCursor) {
      _cursorHideTimer?.cancel();
      _cursorHideTimer = null;
      if (_cursorHidden && mounted) setState(() => _cursorHidden = false);
      return;
    }
    _scheduleCursorHide();
  }

  void _startHudTimer() {
    _hudHideTimer?.cancel();
    if (_menuOpen) return; // 菜单打开期间不武装隐退（UX-VIZ-02）

    // 不论是否在播放都自动隐退（2026-12-04 user 裁定）：旧实现在暂停/
    // 未开引擎时直接 return，HUD 永远留在画面上（窄屏实报"回不去"）。
    _hudHideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _hudVisible) {
        setState(() => _hudVisible = false);
      }
    });
  }

  void _syncHudWithPlayback() {
    // 播放状态翻转只重置自动隐藏计时，不再强制常驻。
    _startHudTimer();
  }

  /// 手动重试：有曲目则重新检索歌词，无曲目则重启媒体会话监听。
  void _retryLyrics() {
    final sync = widget.mediaSync;
    if (sync == null) return;
    if (sync.currentTrack.value.hasContent) {
      unawaited(sync.retryLyrics());
    } else {
      sync.startAutoSync();
    }
  }

  Listenable _lyricsListenableFor(MediaSyncService sync) {
    if (identical(_lyricsListenableSync, sync) && _lyricsListenable != null) {
      return _lyricsListenable!;
    }
    _lyricsListenableSync = sync;
    final permission = sync.sessionPermission;
    _lyricsListenable = Listenable.merge([
      sync.currentLyrics,
      sync.currentTrack,
      sync.lyricsState,
      ?permission,
    ]);
    return _lyricsListenable!;
  }

  /// 构建歌词叠加层：头部展示曲目/检索状态与操作，正文展示歌词或空态反馈。
  Widget _buildLyricsLayer(BuildContext context, AuraPalette p) {
    final sync = widget.mediaSync!;
    final l = l10nOf(context);
    final permission = sync.sessionPermission;

    return AnimatedBuilder(
      animation: _lyricsListenableFor(sync),
      builder: (context, _) {
        final doc = sync.currentLyrics.value;
        final track = sync.currentTrack.value;
        final state = sync.lyricsState.value;
        // Android 未授予「通知使用权」：把空态文案换成授权指引，并给出按钮。
        final needsPermission =
            sync.needsSessionPermission && permission?.value == false;

        final statusTitle = switch (state) {
          LyricsSyncState.idle ||
          LyricsSyncState.noMedia => l.visualizerLyricsNoMedia,
          LyricsSyncState.searching => l.visualizerLyricsSearching,
          LyricsSyncState.ready => l.visualizerLyricsReady,
          LyricsSyncState.notFound => l.visualizerLyricsNotFound,
          LyricsSyncState.unsupported => l.visualizerLyricsUnsupported,
        };
        final ready = state == LyricsSyncState.ready;
        final statusHint = needsPermission
            ? l.visualizerLyricsPermissionHint
            : switch (state) {
                LyricsSyncState.idle ||
                LyricsSyncState.noMedia => l.visualizerLyricsNoMediaHint,
                LyricsSyncState.searching => l.visualizerLyricsSearchingHint,
                LyricsSyncState.ready => doc.artist?.trim() ?? '',
                LyricsSyncState.notFound => l.visualizerLyricsNotFoundHint,
                LyricsSyncState.unsupported =>
                  l.visualizerLyricsUnsupportedHint,
              };

        final docTitle = doc.title?.trim() ?? '';
        final docArtist = doc.artist?.trim() ?? '';
        final hasTrack = track.hasContent;

        final headerTitle = hasTrack
            ? track.title
            : (docTitle.isNotEmpty ? docTitle : statusTitle);
        final headerSubtitle = hasTrack
            ? [
                if (track.artist.isNotEmpty)
                  track.artist
                else if (track.album.isNotEmpty)
                  track.album,
                // 歌词已就绪后不再追加状态字样（仅保留歌手/专辑小字）。
                if (!ready) statusTitle,
              ].join(' · ')
            : (docTitle.isNotEmpty
                  ? docArtist
                  : statusHint);

        final searching = state == LyricsSyncState.searching;

        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              // 浅色底上视效色彩更亮，遮罩需要更实，否则歌词（尤其非当前行）对比不足
              // 2026-11-11：浅色再加实（0.74/0.9 → 0.84/0.94），与歌词行
              // 对比度提升配套（真机反馈浅色歌词偏淡）。
              colors: [
                p.bg.withValues(alpha: p.isDark ? 0.58 : 0.84),
                p.bg.withValues(alpha: p.isDark ? 0.8 : 0.94),
              ],
            ),
          ),
          child: Column(
            children: [
              // 全屏（软件全屏/沉浸）下歌词头部（曲目标题与操作）随 HUD
              // 一起自动隐退，指针活动后恢复；还原档始终显示（2026-12-06）。
              AnimatedSize(
                duration: AuraDur.base,
                curve: AuraCurve.emphasized,
                alignment: Alignment.topCenter,
                child: (widget.displayMode.isExpanded && !_hudVisible)
                    ? const SizedBox(width: double.infinity, height: 0)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AuraSpace.lg,
                          AuraSpace.md,
                          AuraSpace.sm,
                          AuraSpace.sm,
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: searching
                                  ? const CircularProgressIndicator(
                                      strokeWidth: 2,
                                    )
                                  : Icon(
                                      Icons.lyrics_rounded,
                                      size: 18,
                                      color: state == LyricsSyncState.ready
                                          ? p.accent
                                          : p.textDim,
                                    ),
                            ),
                            const SizedBox(width: AuraSpace.sm),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    headerTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: p.text,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  if (headerSubtitle.isNotEmpty)
                                    Text(
                                      headerSubtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: p.textDim,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            _LyricsActionIcon(
                              icon: Icons.refresh_rounded,
                              tooltip: l.visualizerLyricsRetry,
                              color: p.textDim,
                              onPressed: searching ? null : _retryLyrics,
                            ),
                            if (widget.onOpenLocalLrc != null)
                              _LyricsActionIcon(
                                icon: Icons.folder_open_rounded,
                                tooltip: l.visualizerLyricsPickLocal,
                                color: p.textDim,
                                onPressed: widget.onOpenLocalLrc,
                              ),
                            _LyricsActionIcon(
                              icon: Icons.close_rounded,
                              tooltip: l.visualizerHideLyricsTip,
                              color: p.textDim,
                              onPressed: widget.onToggleLyrics,
                            ),
                          ],
                        ),
                      ),
              ),
              Expanded(
                child: doc.isEmpty
                    ? _LyricsEmptyState(
                        busy: searching,
                        icon: switch (state) {
                          LyricsSyncState.searching =>
                            Icons.hourglass_top_rounded,
                          LyricsSyncState.notFound => Icons.search_off_rounded,
                          LyricsSyncState.ready => Icons.lyrics_outlined,
                          LyricsSyncState.unsupported =>
                            Icons.desktop_access_disabled_rounded,
                          LyricsSyncState.idle ||
                          LyricsSyncState.noMedia => Icons.music_off_rounded,
                        },
                        title: statusTitle,
                        hint: statusHint,
                        action: needsPermission
                            ? OutlinedButton.icon(
                                icon: const Icon(
                                  Icons.notifications_active_outlined,
                                  size: 16,
                                ),
                                label: Text(l.visualizerLyricsGrantAccess),
                                onPressed: () => unawaited(
                                  sync.openSessionPermissionSettings(),
                                ),
                              )
                            : null,
                      )
                    : ValueListenableBuilder<int>(
                        valueListenable: sync.activeLineIndex,
                        builder: (_, activeIndex, _) => LyricView(
                          document: doc,
                          activeIndex: activeIndex,
                          showTranslation: widget.config.showTranslation,
                          hoverEnabled: !_cursorHidden,
                          onLineCalibrate: sync.calibrateToLine,
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final palette = VisualizerPalette.resolve(widget.config.colorTheme, p);
    final expanded = widget.displayMode.isExpanded;

    // 滚动唤回底栏（2026-12-14 owner 裁定）：窄屏下该页几乎没有可纵向滑动
    // 的内容，底栏自动隐退后只剩「滑歌词」和「滑可视化工具浮岛」两种办法把
    // 它叫回来——而这两处滚动**都被内层 Scrollable 消费**，外层 Listener 的
    // onPointerDown 收不到（指针信号由最内层先处理，处理完不再向外冒泡），
    // 于是用户在空白处滚轮/下滑毫无反应，底栏出不来。
    //
    // ScrollNotification 是内层 Scrollable 主动向上派发的，能可靠到达这里。
    // 只要收到任何滚动（滚轮、触屏拖动、惯性），就唤回底栏；其余自动隐藏、
    // 计时重置等逻辑完全不变（仍走 _onUserPointerActivity）。
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // notification 只是「发生了滚动」，不拦截——继续向上传递，
        // 以免影响祖先的滚动吸顶/回弹等既有行为。
        _onUserPointerActivity();
        return false;
      },
      child: MouseRegion(
        cursor: _cursorHidden
            ? SystemMouseCursors.none
            : MouseCursor.defer,
        onHover: (_) => _onUserPointerActivity(showCursor: true),
        child: Listener(
          onPointerDown: (_) => _onUserPointerActivity(),
          // 空白处（不可滚动区域）滚轮也要能唤回：Scrollable 只在自己的
          // 命中范围内派发通知，画面空白区不会有 ScrollNotification。
          //
          // 与 ScrollNotification 的关系（2026-12-14）：一次落在可滚动区域
          // 内的滚轮，**两个回调都会收到**——指针信号沿命中链逐层传递
          // （Listener 不消费它，Scrollable 消费后外层 Listener 仍会执行），
          // 随后 Scrollable 再派发 ScrollNotification。这里不区分来源，
          // 统一交给 _onUserPointerActivity 的节流窗去重，因此不会重复
          // 重置计时，也不会造成底栏闪烁。
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              _onUserPointerActivity();
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 单击：菜单开时先关菜单（UX-VIZ-08），否则唤回底栏。
            // 子控件（底栏按钮/歌词行）命中时其手势在竞技场优先，
            // 本回调不会误触发。双击切档只挂空白视口层（UX-VIZ-06），
            // 连点底栏按钮不再串扰成舞台双击。
            onTap: () {
              if (_menuOpen) _closeMenu();
              _onUserPointerActivity();
            },
            child: AnimatedContainer(
              key: const ValueKey('visualizer-stage-frame'),
              duration: AuraDur.base,
              curve: AuraCurve.emphasized,
              decoration: BoxDecoration(
                color: p.bg,
                borderRadius: BorderRadius.circular(
                  expanded ? 0 : AuraRadius.md,
                ),
                border: Border.all(
                  color: expanded
                      ? Colors.transparent
                      : (widget.playing
                            ? palette.primary.withValues(alpha: 0.28)
                            : p.hairline),
                  width: expanded ? 0 : 1,
                ),
              ),
              // 边框留在外层、内容在 ClipRRect 内裁切：避免 clip 反锯齿
              // 在圆角处削掉 1px 边框造成四角发淡不均。
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  expanded ? 0 : math.max(0, AuraRadius.md - 1),
                ),
                child: Stack(
                fit: StackFit.expand,
                children: [
                  // 空白视口双击层（UX-VIZ-06）：HUD/歌词层在其上
                  // 命中优先，双击只在空白画面上切档。
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: widget.onToggleStageMode,
                    ),
                  ),
                  // 主画面渲染视口
                  if (widget.playing)
                    VisualizerCanvasViewport(
                      time: _time,
                      spectrum: _gatedSpectrum,
                      levelL: widget.levelL,
                      levelR: widget.levelR,
                      projectmPcm: widget.projectmPcm,
                      projectMBridge: widget.projectMBridge,
                      config: widget.config,
                      palette: palette,
                      backgroundColor: p.bg,
                      peakEngine: _peakEngine,
                      waveformSynth: _waveformSynth,
                    )
                  // 歌词层开启时空闲占位让位：歌词层自带曲目/状态呈现，
                  // 两层空态同屏会让占位图标与文案透过半透明歌词层与歌词
                  // 行重叠互扰（2026-11-11 真机实报）。
                  else if (!widget.config.showLyrics)
                    VisualizerIdlePlaceholder(emptyText: widget.emptyText),

                  // 歌词层：开启后始终渲染；即使无歌词也显示曲目、检索状态与重试入口。
                  // 独立 RepaintBoundary：视口 30Hz 重绘只更新画布层，
                  // 不把整屏歌词文本/渐变一起拖入每帧光栅化；歌词自身滚动/
                  // 行切换也只重绘本层。
                  if (widget.config.showLyrics && widget.mediaSync != null)
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: _menuOpen
                            // 菜单开时歌词层点击先关菜单（UX-VIZ-08），
                            // 不让歌词滚动与菜单浏览互相打架。
                            ? GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  _closeMenu();
                                  _onUserPointerActivity();
                                },
                                child: _buildLyricsLayer(context, p),
                              )
                            // UX-VIZ-17：歌词滚动不冒泡唤回底栏（读歌词
                            // 时底栏反复弹出遮挡底部行）；唤回仍可点
                            // 空白/移动指针。代价：歌词滚动也不再触发
                            // 页面级 InfoBadge 短暂可见，可接受。
                            : NotificationListener<ScrollNotification>(
                                onNotification: (_) => true,
                                child: _buildLyricsLayer(context, p),
                              ),
                      ),
                    ),

                  // 底部悬浮控制岛 HUD：独立 RepaintBoundary，HUD 自身淡入淡出
                  // 不参与画布层的光栅，避免把静态/动态画面拖入重绘。
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      // UX-VIZ-07：叠加系统手势条安全区，沉浸档底栏
                      // 不压 Android 手势导航区。
                      padding: EdgeInsets.only(
                        bottom:
                            (expanded
                                ? (context.isMobile ? 10 : 20)
                                : (context.isMobile ? 8 : 16)) +
                            MediaQuery.paddingOf(context).bottom,
                      ),
                      child: RepaintBoundary(
                        child: VisualizerHud(
                          config: widget.config,
                          displayMode: widget.displayMode,
                          visible: _hudVisible,
                          onStyleChanged: (style) {
                            _onUserPointerActivity();
                            widget.onStyleChanged(style);
                          },
                          onDisplayModeChanged: (mode) {
                            _onUserPointerActivity();
                            widget.onDisplayModeChanged(mode);
                          },
                          onToggleLyrics: () {
                            _onUserPointerActivity();
                            widget.onToggleLyrics();
                          },
                          onOpenDrawer: () {
                            _onUserPointerActivity();
                            widget.onOpenDrawer();
                          },
                          onPickMilkdropFile: widget.onPickMilkdropFile,
                          onPickMilkdropFolder: widget.onPickMilkdropFolder,
                          milkdropPresets: widget.milkdropPresets,
                          onSelectMilkdropPreset: widget.onSelectMilkdropPreset,
                          menuOpen: _menuOpen,
                          onMenuOpenChanged: widget.onMenuOpenChanged,
                          onPrevPreset: widget.onPrevPreset,
                          onNextPreset: widget.onNextPreset,
                        ),
                      ),
                    ),
                  ),
                ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 歌词层头部的小尺寸动作按钮（重试 / 本地 LRC / 关闭）
class _LyricsActionIcon extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;

  const _LyricsActionIcon({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 18),
      color: color,
      disabledColor: color.withValues(alpha: 0.35),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      constraints: BoxConstraints(
        minWidth: context.touchTargetAtLeast(32),
        minHeight: context.touchTargetAtLeast(32),
      ),
      onPressed: onPressed,
    );
  }
}

/// 无歌词时的可见空态：只给状态说明。
///
/// 2026-10-31：移除居中的「重新获取 / 本地 LRC」按钮——歌词层右上角已有
/// 两个入口图标，空态再放按钮会在沉浸视效上造成干扰；未找到歌词时只保留
/// 一行干净的状态文案。
class _LyricsEmptyState extends StatelessWidget {
  final IconData icon;
  final bool busy;
  final String title;
  final String hint;

  /// 额外动作（Android 通知使用权授权按钮等）。
  final Widget? action;

  const _LyricsEmptyState({
    required this.icon,
    required this.busy,
    required this.title,
    required this.hint,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: AuraSpace.xl,
          vertical: AuraSpace.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: p.accent.withValues(alpha: 0.08),
                border: Border.all(color: p.accent.withValues(alpha: 0.22)),
              ),
              child: Center(
                child: busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        icon,
                        size: 26,
                        color: p.accent.withValues(alpha: 0.8),
                      ),
              ),
            ),
            const SizedBox(height: AuraSpace.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: p.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.45, color: p.textDim),
            ),
            if (action != null) ...[
              const SizedBox(height: AuraSpace.md),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
