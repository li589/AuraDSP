/*
 * main.dart — AuraDSP UI 层入口
 *
 * APP = AuraDSP Engines（驱动层，本机为 auradsp_engine.dll）+ UI（本文件起）。
 * AppModel 创建音频 isolate；UI 仅消费状态与发命令，不触 RT 路径。
 */
import 'dart:async';
import 'dart:ui'
    show
        PlatformDispatcher,
        FrameTiming,
        FramePhase,
        TimingsCallback,
        PointerDeviceKind;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'core/debug/debug_trace.dart';
import 'core/design.dart';
import 'core/io/resource_unpacker.dart';
import 'core/presets.dart';
import 'core/state.dart';
import 'core/theme.dart';
import 'core/ui_helpers.dart';
import 'platform/adapters.dart';
import 'platform/platform_profile.dart';
import 'engine/debug_log.dart';
import 'features/debug/debug_hud.dart';
import 'features/notice_host.dart';
import 'features/visualizer/styles/visualizer_sprite_atlas.dart';
import 'features/shell.dart';
import 'l10n/gen/app_localizations.dart';
import 'ui/aura_dialog.dart';

void main(List<String> args) {
  // 调试总线：--debug / --debug-log=<path> 时才产生结构化 JSONL 事件流。
  DebugTrace.instance.initFromArgs(args);
  DebugTrace.instance.event('lifecycle', 'app.start', data: {'args': args});
  // 全局异常落文件（%TEMP%\auradsp_debug.log），与音频 isolate 共用；
  // 同时进入结构化调试流（若开启）。
  FlutterError.onError = (d) {
    dbgLog('FLUTTER ERROR: ${d.exception}\n${d.stack}');
    DebugTrace.instance.log('error', 'FLUTTER: ${d.exception}');
    FlutterError.presentError(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    dbgLog('PLATFORM ERROR: $e\n$st');
    DebugTrace.instance.log('error', 'PLATFORM: $e');
    return false;
  };
  runZonedGuarded(() => runApp(AuraApp(args: args)), (e, st) {
    dbgLog('ZONE ERROR: $e\n$st');
    DebugTrace.instance.log('error', 'ZONE: $e');
  });
}

/// UX-X-05：全局允许鼠标拖拽滚动。默认 dragDevices 不含 mouse，
/// 窄窗下横向选项条溢出后桌面鼠标拖不动、又无滚动条，用户以为
/// 右侧选项不存在。文本编辑区如需拖选，局部 ScrollConfiguration
/// copyWith 去掉 mouse 即可（见 liveprog 编辑器）。
class AuraScrollBehavior extends MaterialScrollBehavior {
  const AuraScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => {
        ...super.dragDevices,
        PointerDeviceKind.mouse,
      };
}

class AuraApp extends StatefulWidget {
  final List<String> args;
  const AuraApp({super.key, this.args = const []});

  @override
  State<AuraApp> createState() => _AuraAppState();
}

class _AuraAppState extends State<AuraApp> with WidgetsBindingObserver {
  AppModel? _model;

  /// APP1-47：启动关键步失败的 fatal 信息（非空显重试页，
  /// 不再永久转圈）。
  String? _bootError;

  /// 分段兜底：非关键步失败降级继续并记日志。
  Future<void> _bootStep(String name, Future<void> Function() fn) async {
    try {
      await fn();
    } catch (e, st) {
      // 堆栈随 dbgLog 留痕（调试体系门禁禁直接 print）。
      dbgLog('[boot] $name failed (degraded): $e\n$st');
      DebugTrace.instance.log('error', 'BOOT $name: $e');
    }
  }
  // theme 缓存：themeId 不变则复用 ThemeData 对象——AppModel 高频通知
  // （viz 帧/参数拖动）不应反复重建整棵主题（MaterialApp 重建热点）。
  AuraThemeId? _cachedThemeId;
  ThemeData? _cachedTheme;

  /// 性能采样累加器（仅调试模式；见 DebugTrace.frameSample）。
  /// FrameTiming 由系统埋点提供，无需自采样，开销可忽略。
  final List<FrameTiming> _frameTimings = <FrameTiming>[];
  Timer? _frameFlushTimer;
  TimingsCallback? _frameTimingsCallback;

  /// 当前页面标签（性能采样用）：由 ShellGate 切换页面时写入。
  /// 只作分组标记，不参与逻辑判定。
  // ignore: prefer_final_fields  // 页面切换会更新，非一次性赋值
  String _perfRoute = '';
  bool _sessionHeaderWritten = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPerfSampling();
    _boot();
  }

  /// 性能采样接线（2026-12-07 UI 测试体系 S1）。
  ///
  /// 只在调试模式生效：`enabled=false` 时连回调都不注册，发行构建零开销。
  /// 采样窗口 500ms：足够平滑掉单帧抖动，又能让一次交互有 1-2 个采样点。
  void _initPerfSampling() {
    if (!DebugTrace.instance.enabled) return;
    _frameTimingsCallback = (timings) {
      _frameTimings.addAll(timings);
      for (final t in timings) {
        final b = t.buildDuration.inMicroseconds / 1000.0;
        final r = t.rasterDuration.inMicroseconds / 1000.0;
        if (b + r >= 50) {
          DebugTrace.instance.event('perf', 'frame.slow', data: {
            'buildMs': b,
            'rasterMs': r,
            'route': _perfRoute,
          });
        }
      }
    };
    WidgetsBinding.instance.addTimingsCallback(_frameTimingsCallback!);
    _frameFlushTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final batch = List<FrameTiming>.from(_frameTimings);
      _frameTimings.clear();
      if (batch.isEmpty) return;
      var buildUs = 0.0;
      var rasterUs = 0.0;
      var maxBuildUs = 0.0;
      var maxRasterUs = 0.0;
      var jank = 0;

      // 真实窗口跨度（2026-12-07 实测修正）：addTimingsCallback 的批次
      // 由引擎决定，**不保证恰好 500ms**。原来按 n/0.5 算 fps，于是出现
      // 「124 fps 在 500ms 窗口里塞了 62 帧、却记录 1047ms 工作量」这种
      // 物理上不可能的数——真正的问题是那批其实跨了 ~1 秒。
      // 用首末帧的 vsync 时间戳差才是窗口真实长度。
      final firstVsync = batch.first.timestampInMicroseconds(
        FramePhase.vsyncStart,
      );
      final lastVsync = batch.last.timestampInMicroseconds(
        FramePhase.vsyncStart,
      );
      final spanUs = lastVsync > firstVsync ? lastVsync - firstVsync : 0;
      final spanMs = spanUs > 0 ? spanUs / 1000.0 : 500.0;

      // 本批的刷新预算：相邻帧平均间隔。据此判定"这一帧是否超预算"，
      // 而不是拿 60Hz 的 16.7ms 去卡 124Hz 的屏。
      final frameGapUs = batch.length > 1
          ? spanUs / (batch.length - 1)
          : 16700.0;
      final budgetUs = frameGapUs > 0 && frameGapUs < 16700.0
          ? frameGapUs
          : 16700.0;

      for (final t in batch) {
        final buildFrameUs = t.buildDuration.inMicroseconds.toDouble();
        final rasterFrameUs = t.rasterDuration.inMicroseconds.toDouble();
        buildUs += buildFrameUs;
        rasterUs += rasterFrameUs;
        if (buildFrameUs > maxBuildUs) maxBuildUs = buildFrameUs;
        if (rasterFrameUs > maxRasterUs) maxRasterUs = rasterFrameUs;
        // 卡顿判定用「build + raster」，不含 vsync 等待——等下一帧的空闲
        // 不是卡顿。真实卡顿是「这一帧的工作量超过了它的预算」。
        final workUs =
            t.buildDuration.inMicroseconds + t.rasterDuration.inMicroseconds;
        if (workUs > budgetUs) jank++;
      }
      final n = batch.length.toDouble();
      DebugTrace.instance.frameSample(
        fps: n / (spanMs / 1000.0),
        buildMs: buildUs / n / 1000.0,
        rasterMs: rasterUs / n / 1000.0,
        maxBuildMs: maxBuildUs / 1000.0,
        maxRasterMs: maxRasterUs / 1000.0,
        jankFrames: jank,
        windowMs: spanMs.round(),
        route: _perfRoute,
      );
    });
  }

  /// 首帧后补写会话头：此时 MediaQuery 与窗口尺寸才真实可用。
  ///
  /// 同时订阅 visiblePage：性能采样的 route 才有真实值。此前 _perfRoute
  /// 声明了却从未赋值，241 条 frame.sample 的 route 全是空串——按页面对比
  /// 性能就等于没有维度可切。
  void _reportSessionHeader(BuildContext ctx) {
    if (!DebugTrace.instance.enabled) return;
    final mq = MediaQuery.of(ctx);
    final m = _model;
    if (m != null) {
      _perfRoute = m.visiblePage.value.name;
      m.visiblePage.addListener(() {
        _perfRoute = m.visiblePage.value.name;
      });
    }
    DebugTrace.instance.sessionHeader(
      dpr: mq.devicePixelRatio,
      logicalSize: mq.size,
      viewport: mq.size,
      locale: m == null
          ? Localizations.localeOf(ctx).toString()
          : m.locale.toString(),
      themeId: m == null ? '' : m.themeId.name,
      buildType: kReleaseMode ? 'release' : 'debug',
      osDisplay: PlatformProfile.osDisplay,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (PlatformAdapters.instance.window.isVisible) {
        PlatformAdapters.instance.window.setVisible(true);
      }
    }
    // 前台服务：Android 离开前台时保活；回到前台即可收（真处理音频时例外）。
    // M-A3 教训：MediaProjection 授权返回时 onActivityResult 早于 onResume，
    // 若这一支把服务停掉，刚起步的捕获会被一起销毁（系统随后回调 onStop）。
    // 因此捕获占用期间一律不停——真源在 AppModel.captureEngaged。
    // 非 Android 平台注入的是 NullForegroundService（supported=false），零副作用。
    final keepAlive = PlatformAdapters.instance.foregroundService;
    if (keepAlive.supported) {
      if (state == AppLifecycleState.paused) {
        unawaited(keepAlive.start());
      } else if (state == AppLifecycleState.resumed) {
        final m = _model;
        if (m == null || !m.captureEngaged) {
          unawaited(keepAlive.stop());
        }
      }
    }
  }

  ThemeData _themeFor(AppModel m) {
    if (_cachedThemeId != m.themeId) {
      _cachedThemeId = m.themeId;
      _cachedTheme = withAuraExtension(
        buildAuraTheme(m.themeId),
        m.themeId.palette,
      );
    }
    return _cachedTheme!;
  }

  Future<void> _boot() async {
    final adapters = PlatformAdapters.instance;
    // Android 等沙箱平台需在首帧加载 ConfigManager / DefaultsLayer 前注入
    // 私有存储目录（filesDir），避免 HOME 缺失回落到可被清理的系统缓存目录。
    await _bootStep('storage', adapters.storage.init);
    PlatformProfile.configureStorageDirs(
      configDir: adapters.storage.configBaseDir,
      dataDir: adapters.storage.dataBaseDir,
      builtinResourcesDir: adapters.storage.builtinResourcesDir,
    );
    // Android M-A2：首启把随 APK 的轻量资源包解到私有目录并写 builtin_dirs.json。
    // 必须在 AppModel 构造前完成——BuiltinDirs 进程内缓存首次读取结果。
    // 失败不阻塞启动：只是没有内置资源，UI 仍可进入（版本戳已清，下次重试）。
    final resourceUnpack = await ResourceUnpacker.ensureUnpacked();
    if (!resourceUnpack.ok) {
      // 统一调试出口（smoke_debug_policy：禁止直接 print/debugPrint）。
      dbgLog('[resources] unpack failed: $resourceUnpack');
      DebugTrace.instance.log('error', 'RESOURCES: unpack failed');
    }
    // 出厂预设/默认基线资产预载：rootBundle 只有异步 API，而 listAll→
    // ensureInitialized 与 apply 全量复写都在同步路径。必须在 AppModel
    // 构造前完成，否则会话恢复/预设读取拿不到资产数据。
    await _bootStep('preload', PresetLibrary.preloadFactoryAssets);
    // 托盘/关窗拦截（非核心路径：失败不阻塞启动，仅不提供托盘）
    final startInTray =
        widget.args.contains('--tray') ||
        widget.args.contains('-tray') ||
        widget.args.contains('--minimized');
    await _bootStep('window', () => adapters.window.init(startInTray: startInTray));
    if (!mounted) return;
    // 隐藏期图像内存释放（2026-11-12 优化指令）：窗口转入不可见
    // （托盘/最小化）时清图片缓存（含驻留图集），恢复可见后各
    // 图像按需重新解码——用一点恢复延迟换隐藏期的内存与显存。
    adapters.window.visibleListenable.addListener(_onWindowVisibility);
    // 平台端口在组合根注入：core 不 import 具体平台实现（门禁 F11）。
    try {
      setState(
        () => _model ??= AppModel(
        window: adapters.window,
        pluginDirs: adapters.pluginDirs,
        registry: adapters.registry,
        windowsSystem: adapters.windowsSystem,
        audioCapture: adapters.audioCapture,
        audioDevices: adapters.audioDevices,
        shizuku: adapters.shizuku,
        rootEffect: adapters.rootEffect,
        appIcon: adapters.appIcon,
        systemFx: adapters.systemFx,
          testSource: adapters.testSource,
          linuxAudio: adapters.linuxAudio,
          systemMonitorFactory: adapters.systemMonitorFactory,
        ),
      );
    } catch (e, st) {
      dbgLog('[boot] AppModel construct failed: $e\n$st');
      if (mounted) setState(() => _bootError = '$e');
    }
  }

  /// 窗口可见性变化：仅在转入不可见时释放图像内存（转入可见
  /// 无需动作，图像在下一次绘制时按需重新解码/回填）。
  void _onWindowVisibility() {
    if (PlatformAdapters.instance.window.isVisible) return;
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
    VisualizerSpriteAtlas.instance.releaseImage();
  }

  @override
  void dispose() {
    _frameFlushTimer?.cancel();
    _frameFlushTimer = null;
    final timingsCallback = _frameTimingsCallback;
    if (timingsCallback != null) {
      WidgetsBinding.instance.removeTimingsCallback(timingsCallback);
      _frameTimingsCallback = null;
    }
    PlatformAdapters.instance.window.visibleListenable.removeListener(
      _onWindowVisibility,
    );
    WidgetsBinding.instance.removeObserver(this);
    _model?.dispose();
    PlatformAdapters.instance.window.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = _model;
    if (model == null) {
      final bootError = _bootError;
      // UX-X-06：l10n 未就绪的兜底页按系统 locale 三语选串。
      final bootLang = PlatformDispatcher.instance.locale.languageCode;
      final bootTitle = switch (bootLang) {
        'en' => 'AuraDSP failed to start',
        'ja' => 'AuraDSPの起動に失敗しました',
        _ => 'AuraDSP 启动失败',
      };
      final bootRetry = switch (bootLang) {
        'en' => 'Retry',
        'ja' => '再試行',
        _ => '重试',
      };
      return MaterialApp(
        scrollBehavior: const AuraScrollBehavior(),
        home: Scaffold(
          body: Center(
            child: bootError == null
                ? const CircularProgressIndicator()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(bootTitle),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Text(bootError, textAlign: TextAlign.center),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () {
                          setState(() => _bootError = null);
                          _boot();
                        },
                        child: Text(bootRetry),
                      ),
                    ],
                  ),
          ),
        ),
      );
    }
    // 只订阅「外观」计数（主题/语言）。此前监听整份 AppModel：任何参数拖动、
    // 引擎事件、预设载入都会重建 MaterialApp → ShellGate → 六个保活页，
    // 是交互期 CPU 的主要放大器。连接态由 ShellGate 自己订阅 connTick。
    return ValueListenableBuilder<int>(
      valueListenable: model.appearanceTick,
      builder: (_, _, _) {
        return MaterialApp(
          scrollBehavior: const AuraScrollBehavior(),
          title: 'AuraDSP',
          debugShowCheckedModeBanner: false,
          locale: model.locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          onGenerateTitle: (ctx) => l10nOf(ctx).appName,
          theme: _themeFor(model),
          // 主题切换不做 200ms 颜色插值动画：大脚本编辑器每次样式插值
          // 都会触发整稿重排，连续多帧重排会明显卡顿（owner 第10轮反馈）。
          themeAnimationDuration: Duration.zero,
          home: ShellGate(model: model),
          builder: (ctx, child) {
            // 会话头只写一次：首帧后 MediaQuery/窗口尺寸才真实可用。
            if (!_sessionHeaderWritten) {
              _sessionHeaderWritten = true;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _reportSessionHeader(ctx),
              );
            }
            final l = l10nOf(ctx);
            PlatformAdapters.instance.window.applyLocale(
              Localizations.localeOf(ctx).toString(),
              l.trayShow,
              l.sysAutostart,
              l.trayQuit,
            );
            // 避免在根层级包裹 TickerMode(enabled: isVisible)：
            // 根层 TickerMode 曾在最小化还原时因事件滞后或丢包导致全局 Ticker 锁死，
            // 引起 AnimatedSwitcher 页面切换与按钮微交互假死。
            // 显存与后台节流已由 chrome 背景光晕与音频可视化监听器精准独立接管。
            // 此处使用透明 Listener 守卫：任何指针落入均自愈拉起可见性。
            // AuraInputScope 必须包在 Navigator 之外：这样 AppShell 与
            // showDialog 的 Overlay 路由都能读到同一份指针/触屏判定。
            Widget body = AuraInputScope(
              child: child ?? const SizedBox.shrink(),
            );
            // A-08：手机窄屏收紧 Material 控件纵向密度（桌面/平板不变）。
            if (MediaQuery.sizeOf(ctx).width < AuraBreakpoints.tablet) {
              body = Theme(
                data: withAuraCompactDensity(Theme.of(ctx)),
                child: body,
              );
            }
            return Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (e) {
                DebugTrace.instance.pointer(e.position.dx, e.position.dy);
                if (!PlatformAdapters.instance.window.isVisible) {
                  PlatformAdapters.instance.window.setVisible(true);
                }
              },
              onPointerHover: (_) {
                if (!PlatformAdapters.instance.window.isVisible) {
                  PlatformAdapters.instance.window.setVisible(true);
                }
              },
              child: DebugHudOverlay(child: body),
            );
          },
        );
      },
    );
  }
}

/// 连接意图明确后再进 Shell（fatal 时给修复指引，不给白屏）
class ShellGate extends StatelessWidget {
  final AppModel model;
  const ShellGate({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    // 只订阅连接态：参数/事件粗通知不再波及整棵 Shell。
    return ValueListenableBuilder<int>(
      valueListenable: model.connTick,
      builder: (_, _, _) {
        switch (model.conn) {
          case EngineConn.fatal:
            return _FatalPage(msg: model.fatalMsg ?? '');
          case EngineConn.connecting:
          case EngineConn.ready:
            return Stack(
              children: [
                AppShell(model: model),
                NoticeHost(model: model),
              ],
            );
        }
      },
    );
  }
}

class _FatalPage extends StatelessWidget {
  final String msg;
  const _FatalPage({required this.msg});

  @override
  Widget build(BuildContext context) {
    final p = auraDark;
    final l = l10nOf(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: AuraDialogConstraints(
              maxWidth: 520,
              maxHeight: 600,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: p.panel,
                  borderRadius: BorderRadius.circular(AuraRadius.lg),
                  border: Border.all(color: p.error.withValues(alpha: 0.5)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.engineFailed,
                      style: TextStyle(
                        fontFamily: 'AuraDisplay',
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: p.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l.engineFailedBody,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: p.text,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: p.bg,
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        border: Border.all(color: p.hairline),
                      ),
                      child: Text(
                        msg,
                        style: monoOf(p, size: 11, color: p.textDim),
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
