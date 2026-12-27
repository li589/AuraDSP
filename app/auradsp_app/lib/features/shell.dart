/*
 * shell.dart — 应用骨架：左栏导航 + 常驻状态顶栏 + 内容区
 *
 * 层级约定（自上而下三档）：
 *   左栏 = 导航（品牌 / 路由 / 本地装置信息）
 *   顶栏 = 常驻状态（引擎形态 + 三态徽标 + 延迟 + 配色快切），跨页不消失
 *   内容 = 页面（PageScaffold 统一留白）
 *
 * 宽/窄两套导航（[用户裁定 2026-12-03]）：
 *   宽屏（≥600，`context.isMobile == false`）= 左栏页面集 `_widePages`，
 *     桌面保持六项；插件页仅在平台确有插件宿主时出现（见
 *     `PlatformProfile.supportedPluginFormats`）。
 *   窄屏（<600，手机与桌面窄窗）= 底栏四项 + 中心圆形电源开关，
 *     无主页（主页的电源开关上移到底栏，方形开关只留宽屏主页）；
 *     插件不占底栏位（手机端用户极少用、Android 本就不支持插件），
 *     改由顶栏右上角图标进入，且能力表为空时该图标整颗不出现；
 *     窄屏顶栏不再保留配色快切（设置 → 外观 仍有全套主题）。
 *   底栏随内容滚动方向自动收放：向下滚收起（多让 64dp 给内容），
 *     向上滚或回到顶部时滑回。
 *
 * 页面切换走 IndexedStack（P0-1，2026-10-23：原 AnimatedSwitcher 会销毁
 * 非当前页——切页全量重建 + initState 重跑；保活后切页零重建、状态保留，
 * 离屏代价由 hbTick 级联 + visiblePage 定时器门控 + TickerMode 抵消）。
 */
import 'package:material_ui/material_ui.dart';

import '../core/debug/debug_trace.dart';
import '../core/design.dart';
import '../core/nav.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import '../l10n/gen/app_localizations.dart';
import '../platform/platform_profile.dart';
import '../ui/aura_dialog.dart';
import 'chain_page.dart';
import 'effects_page.dart';
import 'home_page.dart';
import 'preset_sheet.dart';
import 'liveprog_page.dart';
import 'plugins_page.dart';
import 'settings_page.dart';
import 'visualizer/lyrics/services/media_sync_service.dart';
import 'visualizer_page.dart';
import 'widgets.dart';

/// 底栏高度（内容区下留位与底栏自身共用同一常量，避免两处漂移）。
const double _kBottomNavH = 64.0;

/// 底栏中心圆形电源开关直径（≥48 触控目标；视觉比导航图标更突出）。
const double _kBottomPowerD = 52.0;

/// 中心开关占位宽（比直径宽 24：与两侧导航项留呼吸，360 下仍不挤）。
const double _kBottomPowerSlotW = 76.0;

/// 窄屏底栏页序（不含主页与插件页，见文件头）。
const List<AppPage> _kNarrowPages = <AppPage>[
  AppPage.effects,
  AppPage.liveprog,
  AppPage.chain,
  AppPage.visualizer,
];

/// 底栏自动收放的滚动累计阈值（px）：太小会把抖动当方向，太大要滚很久。
const double _kBarHideDelta = 24.0;
const double _kBarShowDelta = 12.0;

class AppShell extends StatefulWidget {
  final AppModel model;
  const AppShell({super.key, required this.model});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  /// 语义页（不是数组下标）：宽/窄两套导航页集长度不同，用语义页跨断点
  /// 保位——1200→360 缩放时下标会错位到别的页，语义页不会。
  AppPage _page = AppPage.home;

  bool _railCollapsed = false;

  /// 窄屏底栏是否被滚动收起。
  bool _barHidden = false;

  /// 期望的底栏状态（滚动判定先写这里，帧后再落到 `_barHidden`）。
  ///
  /// 为什么不直接 setState：底栏收起会让内容视口长高 64dp，
  /// `ScrollPosition.applyContentDimensions` 可能在**布局阶段**夹紧
  /// pixels 并派发 ScrollUpdateNotification——此时改树必撞
  /// "setState() called during build/layout"。统一排到帧后，反馈环断开。
  bool _desiredBarHidden = false;
  bool _barSyncQueued = false;

  /// 滚动方向累计量（向上为负）。
  double _scrollAccum = 0;

  /// 断点/能力变化引起的页位纠偏是否已排队（每帧最多一次）。
  bool _pageSyncQueued = false;

  // 页面实例缓存（P0-1）：IndexedStack 保活——切页复用既有 State
  // （保滚动/折叠态、避免 initState 重跑），也避免 build 每帧构造页面对象。
  //
  // 惰性实例化（2026-10-29）：启动只构建当前页；其余页在首次访问时
  // 才 mount，之后照旧保活。原实现 6 页全量 initState（含 Liveprog 编辑器、
  // 插件表、效果器全量卡片）是启动峰值内存/CPU 的主要来源之一。
  // 2026-12-03：不再在 initState 抢建 Home——窄屏根本没有主页，Android
  // 启动不该为它付 initState 成本；首帧由 build 里的 `_pageAt` 同步建。
  late final List<Widget?> _pages = List<Widget?>.filled(
    AppPage.values.length,
    null,
  );

  /// 每页包装器缓存：窗口缩放时复用同一包装器实例，避免离屏保活页
  /// 被当作新子项更新（否则仍会重建/重排所有已访问页）。
  final List<Widget?> _pageWrappers = List<Widget?>.filled(
    AppPage.values.length,
    null,
  );
  final List<bool> _pageWrapperActive = List<bool>.filled(
    AppPage.values.length,
    false,
  );

  /// 离屏页冻结的 MediaQuery 与页面区尺寸：窗口缩放时离屏保活页不随根
  /// MediaQuery 重建，且用冻结约束跳过重排（切回时再按当前尺寸重排一次）。
  final List<MediaQueryData?> _pageMediaQuery = List<MediaQueryData?>.filled(
    AppPage.values.length,
    null,
  );
  final List<Size?> _pageSize = List<Size?>.filled(
    AppPage.values.length,
    null,
  );

  @override
  void initState() {
    super.initState();
    final m = widget.model;
    if (!m.isTesting &&
        (PlatformProfile.os == 'windows' || PlatformProfile.os == 'linux')) {
      MediaSyncService.instance.setLyricsSource(
        m.visualizerConfig.value.lyricsSource,
      );
      MediaSyncService.instance.startAutoSync();
    }
  }

  @override
  void dispose() {
    if (!widget.model.isTesting &&
        (PlatformProfile.os == 'windows' || PlatformProfile.os == 'linux')) {
      MediaSyncService.instance.dispose();
    }
    super.dispose();
  }

  /// 宽屏左栏页集：插件页只在该平台确有插件宿主时出现
  /// （Android/iOS/macOS 能力表为空 → 整页不可达，与门禁同源）。
  List<AppPage> get _widePages => <AppPage>[
    AppPage.home,
    AppPage.effects,
    AppPage.liveprog,
    if (PlatformProfile.supportsPlugins) AppPage.plugins,
    AppPage.chain,
    AppPage.visualizer,
  ];

  /// 该页在当前断点下是否可达。
  ///
  /// 注意与"是否占导航位"区分：插件页在窄屏不占底栏位，但顶栏图标能进，
  /// 因此可达；窄屏不可达的只有主页（开关已下移到底栏中心）。
  bool _isReachable(bool narrow, AppPage page) {
    if (page == AppPage.plugins) return PlatformProfile.supportsPlugins;
    if (narrow && page == AppPage.home) return false;
    return true;
  }

  /// 当前断点下可停留的页：不可达的（窄屏主页、无宿主时的插件页）
  /// 落到该断点的默认页。
  AppPage _resolvePage(bool narrow) => _isReachable(narrow, _page)
      ? _page
      : (narrow ? AppPage.effects : AppPage.home);

  /// 页位纠偏：不在 build 里改状态（会撞 setState-during-build），
  /// 排到帧后统一改 `_page` 与 `visiblePage` 门控。
  /// 帧后重新按当前断点求目标，避免排队期间用户手动切页被旧目标覆盖。
  void _syncPageAfterFrame(AppPage target) {
    if (target == _page || _pageSyncQueued) return;
    _pageSyncQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pageSyncQueued = false;
      if (!mounted) return;
      final current = _resolvePage(context.isMobile);
      if (_page == current) return;
      setState(() => _page = current);
      widget.model.visiblePage.value = current;
    });
  }

  /// 取（必要时创建）指定页实例；创建结果写回缓存，后续切页零重建。
  Widget _pageAt(int i) {
    final cached = _pages[i];
    if (cached != null) return cached;
    final m = widget.model;
    final created = switch (i) {
      0 => HomePage(model: m),
      1 => EffectsPage(model: m),
      2 => LiveprogPage(model: m),
      3 => PluginsPage(model: m),
      4 => ChainPage(model: m, onOpenPage: _selectPage),
      _ => VisualizerPage(model: m),
    };
    _pages[i] = created;
    return created;
  }

  /// 取页面包装器：当前页跟随根 MediaQuery/当前尺寸；离屏页冻结最后一次
  /// 可见时的 MediaQuery 与尺寸并复用包装器，窗口缩放时不再重建/重排离屏
  /// 保活页（IndexedStack 仍保留元素树，切回零重建）。
  Widget _pageWrapperAt(
    int i,
    bool active,
    MediaQueryData current,
    Size currentSize,
  ) {
    if (active) {
      _pageMediaQuery[i] = current;
      _pageSize[i] = currentSize;
      _pageWrappers[i] = null;
      _pageWrapperActive[i] = true;
      return MediaQuery(
        data: current,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          maxWidth: currentSize.width,
          minHeight: 0,
          maxHeight: currentSize.height,
          child: TickerMode(enabled: true, child: _pageAt(i)),
        ),
      );
    }
    if (_pages[i] == null) return const SizedBox.shrink();
    final cached = _pageWrappers[i];
    if (cached != null && !_pageWrapperActive[i]) return cached;
    final frozenMq = _pageMediaQuery[i] ?? current;
    final frozenSize = _pageSize[i] ?? currentSize;
    final wrapper = MediaQuery(
      data: frozenMq,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: 0,
        maxWidth: frozenSize.width,
        minHeight: 0,
        maxHeight: frozenSize.height,
        child: TickerMode(enabled: false, child: _pageAt(i)),
      ),
    );
    _pageWrappers[i] = wrapper;
    _pageWrapperActive[i] = false;
    return wrapper;
  }

  void _selectPage(AppPage page) {
    if (_page == page) {
      // 重复点击当前页：只把自动收起的底栏叫回来（常见"点一下看看"手势）。
      if (_barHidden) {
        setState(() {
          _barHidden = false;
          _desiredBarHidden = false;
        });
      }
      return;
    }
    setState(() {
      _page = page;
      _barHidden = false;
      _desiredBarHidden = false;
      _scrollAccum = 0;
    });
    // P0-1：定时器可见性门控 + R2 高频消费点门控
    widget.model.visiblePage.value = page;
  }

  /// 底栏状态落盘：先写期望值，帧后统一 setState（见 `_desiredBarHidden`）。
  void _queueBarState(bool hidden) {
    _desiredBarHidden = hidden;
    if (_barSyncQueued) return;
    _barSyncQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _barSyncQueued = false;
      if (!mounted || _barHidden == _desiredBarHidden) return;
      setState(() => _barHidden = _desiredBarHidden);
    });
  }

  /// 底栏自动收放（[用户裁定 2026-12-03]）：只认窄屏、只认页面主滚动
  /// （depth 0 纵向）。向下滚过阈值收起，向上滚过阈值或回到顶部滑回。
  bool _onScroll(ScrollNotification n) {
    if (!context.isMobile) return false;
    if (n.depth != 0) return false;
    if (n.metrics.axis != Axis.vertical) return false;
    if (n.metrics.maxScrollExtent <= 0) return false;
    if (widget.model.visualizerImmersive.value) return false;

    if (n is ScrollStartNotification) {
      _scrollAccum = 0;
      return false;
    }
    if (n is ScrollUpdateNotification) {
      final d = n.scrollDelta ?? 0;
      if (d > 0) {
        // 换向先清零：反向的第一段位移不该被上一段的反号抵消
        _scrollAccum = _scrollAccum < 0 ? d : _scrollAccum + d;
        // 收起底栏会让内容视口增高 _kBottomNavH。若收起后剩余滚动量
        // 不足以触发「向上滑回」，底栏会永久卡在隐藏态（2026-12-04
        // 紧凑输入卡使默认分类内容几乎一屏放得下，实测复现）。这里
        // 只允许在收起后仍能滑回的页面上隐藏。
        final remainsScrollable =
            n.metrics.maxScrollExtent > _kBottomNavH + _kBarShowDelta;
        if (!_barHidden && remainsScrollable && _scrollAccum > _kBarHideDelta) {
          _scrollAccum = 0;
          _queueBarState(true);
        }
      } else if (d < 0) {
        _scrollAccum = _scrollAccum > 0 ? d : _scrollAccum + d;
        if (_barHidden && _scrollAccum < -_kBarShowDelta) {
          _scrollAccum = 0;
          _queueBarState(false);
        }
      }
    }
    // 回到顶部一定要把底栏叫回来（否则用户在页首无处可点）。
    if (_barHidden && n.metrics.extentBefore <= 0) {
      _scrollAccum = 0;
      _queueBarState(false);
    }
    return false;
  }

  String _labelOf(AppLocalizations l, AppPage page) => switch (page) {
    AppPage.home => l.navHome,
    AppPage.effects => l.navEffects,
    AppPage.liveprog => l.navLiveprog,
    AppPage.plugins => l.navPlugins,
    AppPage.chain => l.navChain,
    AppPage.visualizer => l.navVisualizer,
  };

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final m = widget.model;
    final l = l10nOf(context);
    final mediaQuery = MediaQuery.of(context);
    final isMobile = context.isMobile;
    final page = _resolvePage(isMobile);
    _syncPageAfterFrame(page);

    final labels = <AppPage, String>{
      for (final pg in AppPage.values) pg: _labelOf(l, pg),
    };
    final railWidth = _railCollapsed ? AuraSize.railMinW : AuraSize.railW;

    // UX-SHELL-32：Android 返回键逐级回退——沉浸先退沉浸、底栏收起先
    // 唤回、非默认页先回默认页，默认页才放行退出。对话框/面板是上层
    // 路由，先于本 PopScope 消费返回，不会双重拦截。
    // M-14（2026-12-21）：同根路由上可视化页也有 PopScope（抽屉 / 底栏
    // 菜单 / 显示档）。两侧都会收到 didPop=false 回调，且本回调先跑——
    // 页面经 m.visualizerInnerBack 声明「仍有内层可退」时外壳不得接管，
    // 否则抽屉开着也会直接切走。外壳只在页面无可退层级时接管。
    final defaultPage = isMobile ? AppPage.effects : AppPage.home;
    return PopScope(
      canPop: page == defaultPage &&
          !_barHidden &&
          !m.visualizerImmersive.value &&
          !m.visualizerInnerBack.value,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (m.visualizerInnerBack.value) return; // 页面自己消费这一下
        if (m.visualizerImmersive.value) {
          m.visualizerImmersive.value = false;
        } else if (_barHidden) {
          setState(() {
            _barHidden = false;
            _desiredBarHidden = false;
          });
        } else if (page != defaultPage) {
          _selectPage(defaultPage);
        }
      },
      child: Scaffold(
      // SafeArea 在桌面无 padding 时零副作用；Android 竖屏用来避开
      // 状态栏/手势条，底部导航因此不会压到系统手势区。
      body: SafeArea(
        child: ValueListenableBuilder<bool>(
          valueListenable: m.visualizerImmersive,
          builder: (_, immersive, _) {
            final showRail = !immersive && !isMobile;
            final showBottomNav = !immersive && isMobile && !_barHidden;
            return Stack(
              children: [
                // 内容层：左/下留位随断点即时切换，不参与动画。若这里也用
                // AnimatedPositioned，跨断点过程中内容会被逐帧压窄，
                // 中途必然触发一次 RenderFlex 溢出（实测）。
                //
                // 底栏让位走内层 AnimatedPadding：只动纵向留白，不碰横向，
                // 因此底栏自动收放时不会复现上面那个压窄溢出。
                Positioned(
                  left: showRail ? railWidth + 1 : 0,
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: AnimatedPadding(
                    duration: AuraDur.base,
                    curve: AuraCurve.emphasized,
                    padding: EdgeInsets.only(
                      bottom: showBottomNav ? _kBottomNavH : 0,
                    ),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onScroll,
                      child: Column(
                        children: [
                          // 仅视效沉浸档：折叠顶部状态栏
                          if (!immersive) ...[
                            _TopBar(
                              model: m,
                              selectedPage: page,
                              onCycleTheme: _cycleTheme,
                              onOpenSettings: _openSettings,
                              onOpenPlugins: PlatformProfile.supportsPlugins
                                  ? () => _selectPage(AppPage.plugins)
                                  : null,
                            ),
                            Container(height: 1, color: p.hairline),
                          ],
                          Expanded(
                            // P0-1（2026-10-23）：AnimatedSwitcher → IndexedStack。
                            // 原实现切页销毁非当前页（initState 重跑、定时器重启、
                            // settings 全量重建）；保活后切页复用 State、滚动/展开态保留。
                            // 2026-12-26：去掉每次切页的整页渐入/上浮动画（回访页
                            // 重播从下往上渐入即来自旧 _PageTransitionChild）。
                            // 窗口缩放/全屏时离屏页冻结 MediaQuery 与尺寸（见
                            // _pageWrapperAt），不再随根 MediaQuery 重建/重排。
                            // 配套：离屏页仍在树上——1s 心跳改走 hbTick 级联（P0-2），
                            // 页面定时器按 model.visiblePage 门控，TickerMode 停离屏动画。
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final size = constraints.biggest;
                                return IndexedStack(
                                  index: page.index,
                                  children: [
                                    for (var i = 0; i < _pages.length; i++)
                                      _pageWrapperAt(
                                        i,
                                        i == page.index,
                                        mediaQuery,
                                        size,
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // 左栏：≥600 显示；<600 由底栏接管。隐藏时移出视口而非
                // 移出树，保证动画可逆且不丢导航状态。
                AnimatedPositioned(
                  duration: AuraDur.base,
                  curve: AuraCurve.emphasized,
                  left: showRail ? 0 : -(railWidth + 1),
                  top: 0,
                  bottom: 0,
                  width: railWidth + 1,
                  child: ExcludeSemantics(
                    excluding: !showRail,
                    child: IgnorePointer(
                      ignoring: !showRail,
                      child: Row(
                        children: [
                          _Rail(
                            key: const ValueKey<String>('shell.rail'),
                            pages: _widePages,
                            labels: labels,
                            current: page,
                            onSelect: _selectPage,
                            model: m,
                            collapsed: _railCollapsed,
                            onToggle: () => setState(
                              () => _railCollapsed = !_railCollapsed,
                            ),
                          ),
                          Container(width: 1, color: p.hairline),
                        ],
                      ),
                    ),
                  ),
                ),
                // 底栏：仅 <600。四项 + 中心圆形电源开关；滚动自动收放。
                // 收起位移比栏高多让 48：开关带 accent 光晕（blur 16 + spread 1），
                // 只移一个栏高时，光晕上缘会在屏幕底边透出一道极淡的绿边
                // （真机实测 maxG≈38/255，切旁路后消失）。多推 48 彻底出屏。
                // UX-SHELL-24：底栏收起时底边留把手，点按/上滑唤回，
                // 不必先上滚页面。
                if (isMobile && !immersive && _barHidden)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 28,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() {
                        _barHidden = false;
                        _desiredBarHidden = false;
                      }),
                      onVerticalDragEnd: (d) {
                        if ((d.primaryVelocity ?? 0) < 0) {
                          setState(() {
                            _barHidden = false;
                            _desiredBarHidden = false;
                          });
                        }
                      },
                      child: Center(
                        child: Container(
                          width: 44,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: p.textDim.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                AnimatedPositioned(
                  duration: AuraDur.base,
                  curve: AuraCurve.emphasized,
                  left: 0,
                  right: 0,
                  bottom: showBottomNav ? 0 : -(_kBottomNavH + 48),
                  height: _kBottomNavH,
                  child: ExcludeSemantics(
                    excluding: !showBottomNav,
                    child: IgnorePointer(
                      ignoring: !showBottomNav,
                      child: _BottomNav(
                        key: const ValueKey<String>('shell.bottomNav'),
                        pages: _kNarrowPages,
                        labels: labels,
                        current: page,
                        onSelect: _selectPage,
                        model: m,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      ),
    );
  }

  void _openSettings() {
    showDialog<void>(
      context: context,
      // 遮罩固定黑色半透明（与主题无关）：barrierColor 在 open 时求值一次，
      // 若跟主题走，切换主题后遮罩过期。面板底色/边框在 builder 内按当前
      // 主题取，随主题重建（此前在外层抓取 palette 导致底板保持旧主题）。
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (ctx) {
        final p = paletteOf(ctx);
        return Dialog(
          // 面板自身提供底色（此前 transparent 导致"无背景"）
          backgroundColor: p.panel,
          surfaceTintColor: Colors.transparent,
          // UX-SHELL-31：横屏矮高时内边距收小，内容区多留高度。
          insetPadding: ctx.isMobile
              ? EdgeInsets.all(
                  MediaQuery.sizeOf(ctx).height < 480
                      ? AuraSpace.sm
                      : AuraSpace.md,
                )
              : const EdgeInsets.all(AuraSpace.xl),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.lg),
            side: BorderSide(color: p.hairline),
          ),
          child: AuraDialogConstraints(
            maxWidth: 720,
            maxHeight: 640,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AuraRadius.lg),
              child: Stack(
                children: [
                  MediaQuery.removePadding(
                    context: ctx,
                    removeTop: true,
                    removeBottom: true,
                    child: SettingsPage(model: widget.model),
                  ),
                  // UX-SHELL-31：外壳给显式关闭钮，不依赖设置页自身入口。
                  Positioned(
                    top: AuraSpace.xs,
                    right: AuraSpace.xs,
                    child: IconButton(
                      tooltip: l10nOf(ctx).dlgClose,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: paletteOf(ctx).textDim,
                      ),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _cycleTheme() {
    final all = AuraThemeId.values;
    final next = all[(widget.model.themeId.index + 1) % all.length];
    widget.model.setTheme(next);
  }
}

/* ==================== 左栏 ==================== */

class _Rail extends StatelessWidget {
  final List<AppPage> pages;
  final Map<AppPage, String> labels;
  final AppPage current;
  final ValueChanged<AppPage> onSelect;
  final AppModel model;
  final bool collapsed;
  final VoidCallback onToggle;

  const _Rail({
    super.key,
    required this.pages,
    required this.labels,
    required this.current,
    required this.onSelect,
    required this.model,
    required this.collapsed,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    return AnimatedContainer(
      duration: AuraDur.base,
      curve: AuraCurve.emphasized,
      width: collapsed ? AuraSize.railMinW : AuraSize.railW,
      child: Column(
        crossAxisAlignment: collapsed
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          // 品牌（收起时只留几何标记 + 展开按钮）
          Padding(
            padding: EdgeInsets.fromLTRB(
              collapsed ? AuraSpace.sm : AuraSpace.lg,
              AuraSpace.xl + AuraSpace.xs,
              collapsed ? AuraSpace.sm : AuraSpace.lg,
              0,
            ),
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                // 2026-12-16：rail 从折叠(48)展开到 184 的动画期间，
                // collapsed 已变 false 但实际宽度还在 48~184 之间——
                // 展开态品牌行需要 ≥ ~100px，中途会溢出报 RenderFlex
                // overflow（此前从不暴露：折叠态点不到展开入口）。
                // 用当前约束决定画哪种形态。
                final wideEnough =
                    constraints.maxWidth >= AuraSize.railW * 0.80;
                return collapsed || !wideEnough
                    ? _BrandTapTarget(
                        onTap: onToggle,
                        tip: l10nOf(context).railExpandTip,
                        child: _BrandMark(p: p),
                      )
                    : Row(
                        children: [
                          _BrandMark(p: p),
                          const SizedBox(width: AuraSpace.sm + 2),
                          // Expanded + 省略号：字号放大/回退字体偏宽时不再顶出
                          // 固定宽的导航栏（此前在测试字体下溢出 6.6px）。
                          Expanded(
                            child: Text(
                              'AuraDSP',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'AuraDisplay',
                                fontFamilyFallback: kDisplayCjkFallback,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                color: p.text,
                              ),
                            ),
                          ),
                          // 2026-12-16：这里的 collapsed 此前硬编码为 false，
                          // 导致折叠态下 tooltip/语义/录制 label 永远说「收起」。
                          // 传真实值，录制 hit 的 label 也才会随状态变化。
                          _RailToggle(collapsed: collapsed, onTap: onToggle),
                        ],
                      );
              },
            ),
          ),
          const SizedBox(height: AuraSpace.xl),
          // 导航：极限高度/大字号下可纵向滚动。UX-SHELL-23：桌面指针
          // 环境显示细滚动条给位置指示（触屏不常显，系统默认行为）。
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: !context.usesTouchInput),
              child: SingleChildScrollView(
                key: const ValueKey<String>('shell.railNavScroll'),
                physics: const ClampingScrollPhysics(),
                padding: EdgeInsets.symmetric(
                  horizontal: collapsed ? AuraSpace.sm : AuraSpace.lg,
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < pages.length; i++)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: i == pages.length - 1 ? 0 : AuraSpace.xs,
                        ),
                        child: _NavItem(
                          key: ValueKey<String>(
                            'shell.railNav.${pages[i].name}',
                          ),
                          icon: _navIcon(pages[i]),
                          activeIcon: _navIcon(pages[i], active: true),
                          label: labels[pages[i]] ?? '',
                          selected: current == pages[i],
                          onTap: () => onSelect(pages[i]),
                          collapsed: collapsed,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // 底部装置信息（收起时隐藏）；设置入口已移至顶栏右上角齿轮
          if (!collapsed)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AuraSpace.lg,
                0,
                AuraSpace.lg,
                AuraSpace.xl,
              ),
              child: ListenableBuilder(
                listenable: model,
                builder: (_, _) {
                  final info = model.info;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(height: 1, color: p.hairline),
                      const SizedBox(height: AuraSpace.md),
                      Text(
                        info == null
                            ? l.engineForm
                            : 'ABI v${info.abi} · ${PlatformProfile.formLabel}',
                        style: monoOf(
                          p,
                          size: 10,
                          color: p.textDim.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                  );
                },
              ),
            )
          else
            const SizedBox(height: AuraSpace.xl),
        ],
      ),
    );
  }
}

/// 导航图标（宽/窄两套导航共用一张表，避免两处图标漂移）。
({IconData icon, IconData active}) _navGlyphs(AppPage page) => switch (page) {
  AppPage.home => (icon: Icons.home_outlined, active: Icons.home),
  AppPage.effects => (icon: Icons.tune_outlined, active: Icons.tune),
  AppPage.liveprog => (icon: Icons.code_rounded, active: Icons.code),
  AppPage.plugins => (
    icon: Icons.extension_outlined,
    active: Icons.extension,
  ),
  AppPage.chain => (
    icon: Icons.swap_vertical_circle_outlined,
    active: Icons.swap_vert,
  ),
  AppPage.visualizer => (
    icon: Icons.bar_chart_outlined,
    active: Icons.bar_chart,
  ),
};

IconData _navIcon(AppPage page, {bool active = false}) {
  final g = _navGlyphs(page);
  return active ? g.active : g.icon;
}

/// <600 的底部导航：效果 / 脚本 / [圆形电源开关] / 处理链 / 可视化。
/// 触控目标高度 64（≥48dp），标签单行省略，避免窄屏横向溢出。
///
/// [用户裁定 2026-12-03] 窄屏不再有主页：主页的电源开关上移到这里，
/// 语义与主页方形开关一致（亮 = 处理中、灭 = 旁路），只是改成圆形。
class _BottomNav extends StatelessWidget {
  final List<AppPage> pages;
  final Map<AppPage, String> labels;
  final AppPage current;
  final ValueChanged<AppPage> onSelect;
  final AppModel model;

  const _BottomNav({
    super.key,
    required this.pages,
    required this.labels,
    required this.current,
    required this.onSelect,
    required this.model,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    Widget item(AppPage page) => Expanded(
      child: _BottomNavItem(
        key: ValueKey<String>('shell.nav.${page.name}'),
        icon: _navIcon(page),
        activeIcon: _navIcon(page, active: true),
        label: labels[page] ?? '',
        selected: current == page,
        onTap: () => onSelect(page),
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.bg,
        border: Border(top: BorderSide(color: p.hairline)),
      ),
      child: Row(
        children: [
          item(pages[0]),
          item(pages[1]),
          SizedBox(
            width: _kBottomPowerSlotW,
            child: Center(child: _BottomPowerSwitch(model: model)),
          ),
          item(pages[2]),
          item(pages[3]),
        ],
      ),
    );
  }
}

/// 底栏中心大圆形电源开关（JamesDSP/Wavelet 同形态）。
///
/// 语义与主页方形开关一致：亮（accent 填充 + 光晕）= 处理中，灭 = 旁路。
/// 引擎侧 bypass 语义不变，这里只是换了个形装。
class _BottomPowerSwitch extends StatefulWidget {
  final AppModel model;
  const _BottomPowerSwitch({required this.model});

  @override
  State<_BottomPowerSwitch> createState() => _BottomPowerSwitchState();
}

class _BottomPowerSwitchState extends State<_BottomPowerSwitch> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    DebugTrace.instance.registerControl('shell.bottomPower', kind: 'power');
    return ListenableBuilder(
      listenable: widget.model,
      builder: (_, _) {
        // 亮 = 处理中。桌面取 !bypass；Android 取真实捕获态（powerOn
        // 单点定义——进程重启后 MediaProjection 授权不会自动恢复，
        // 不能用 !bypass 显示成"已开启"）。
        final processing = widget.model.powerOn;
        final fg = processing ? p.accentContrast : p.textDim;
        return Tooltip(
          message: processing ? l.shellPowerToBypass : l.shellPowerToStart,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() {
              _hover = false;
              _down = false;
            }),
            child: Semantics(
              button: true,
              toggled: processing,
              label: processing ? l.stateProcessing : l.stateBypass,
              // Builder 给出带 key 的 GestureDetector 自己的 context：录制矩形、
              // ValueKey 与回放时的 find.byKey 必须同指一个 RenderBox（§6.4）。
              child: Builder(
                builder: (powerCtx) => GestureDetector(
                  key: const ValueKey<String>('shell.bottomPower'),
                  // opaque：整圆可点，未 hover 的透明边也不能漏命中
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (_) => setState(() => _down = true),
                  onTapUp: (_) => setState(() => _down = false),
                  onTapCancel: () => setState(() => _down = false),
                  onTap: () {
                    DebugTrace.instance.controlHit(
                      'shell.bottomPower',
                      context: powerCtx,
                      widget: 'power',
                      section: 'shell',
                      label: processing ? l.stateProcessing : l.stateBypass,
                      value: !processing,
                    );
                    // Android：这一步同时起停无 Root 捕获（授权框在这里弹）
                    widget.model.togglePower();
                  },
                  child: AnimatedScale(
                    duration: AuraDur.instant,
                    scale: _down ? 0.92 : 1.0,
                    child: AnimatedContainer(
                      duration: AuraDur.base,
                      curve: AuraCurve.emphasized,
                      width: _kBottomPowerD,
                      height: _kBottomPowerD,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: processing ? p.accent : p.panelRaised,
                        border: Border.all(
                          color: processing
                              ? p.accent
                              : (_hover
                                    ? p.textDim.withValues(alpha: 0.5)
                                    : p.hairline),
                        ),
                        // 处理中给一圈柔和光晕：手机上没有延迟读数，
                        // 这颗开关就是唯一"正在出声"的强信号。
                        boxShadow: processing
                            ? [
                                BoxShadow(
                                  color: p.accent.withValues(
                                    alpha: _hover ? 0.42 : 0.30,
                                  ),
                                  blurRadius: 16,
                                  spreadRadius: 1,
                                ),
                              ]
                            : null,
                      ),
                      child: Icon(
                        Icons.power_settings_new,
                        size: 24,
                        color: fg,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 录制 id 与自动化定位共用同一个 ValueKey，避免本地化文案进入 id。
String _traceIdFromKey(Key? key, String fallback) =>
    key is ValueKey<String> ? key.value : fallback;

class _BottomNavItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _BottomNavItem({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final fg = selected ? p.accent : p.textDim;
    // 构建期按录制 id 登记（与下方 controlHit 同源），没点到的导航项也进分母。
    DebugTrace.instance.registerControl(
      _traceIdFromKey(key, 'shell.nav.$label'),
      kind: 'navBottom',
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: () {
          // 窄窗口下的底部导航（S2 接入）：key 已在构造处给出
          // （shell.nav.<page>），这里补几何上报。
          DebugTrace.instance.controlHit(
            _traceIdFromKey(key, 'shell.nav.$label'),
            context: context,
            widget: 'navBottom',
            section: 'shell',
            label: label,
          );
          onTap();
        },
        child: SizedBox(
          height: _kBottomNavH,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: AuraDur.fast,
                curve: AuraCurve.standard,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? p.accent.withValues(alpha: 0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(AuraRadius.sm),
                ),
                child: Icon(selected ? activeIcon : icon, size: 20, color: fg),
              ),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                // UX-SHELL-06：11px + 缩字显示全，长语言不截断。
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                  label,
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'AuraDisplay',
                    fontFamilyFallback: kBodyCjkFallback,
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
                  ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 同心方块几何标记（呼应 "aura" 的环）
/// 收起态的品牌标记：可点击展开（hover 有反馈）
class _BrandTapTarget extends StatefulWidget {
  final VoidCallback onTap;
  final String tip;
  final Widget child;
  const _BrandTapTarget({
    required this.onTap,
    required this.tip,
    required this.child,
  });

  @override
  State<_BrandTapTarget> createState() => _BrandTapTargetState();
}

class _BrandTapTargetState extends State<_BrandTapTarget> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // 同 _NavItem：透明黑 → 不透明浅色的插值会闪灰，改为同 RGB 只动 alpha。
    final hoverBg = hoverOn(p, alpha: 0.08);
    return Center(
      child: Tooltip(
        message: widget.tip,
        child: Semantics(
          button: true,
          label: widget.tip,
          child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Builder(
            builder: (brandCtx) => GestureDetector(
              // 2026-12-16：折叠态下品牌标记是唯一的「展开」入口。
              // 过去这里既没有 ValueKey 也没有 controlHit，导致录制链断裂：
              // 用户先点 railToggle 折叠，再点品牌标记展开 —— 第二次点击
              // 没被记录，回放时就停在折叠态，后续所有 railNav 断言全错。
              key: const ValueKey<String>('shell.brandExpand'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                DebugTrace.instance.controlHit(
                  'shell.brandExpand',
                  context: brandCtx,
                  widget: 'railToggle',
                  section: 'shell',
                  label: 'expand',
                  value: true,
                );
                widget.onTap();
              },
              child: SizedBox(
              width: context.touchTargetAtLeast(32),
              height: context.touchTargetAtLeast(32),
              child: Center(
                child: AnimatedContainer(
              duration: AuraDur.fast,
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _hover ? hoverBg : hoverBg.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(AuraRadius.sm),
                border: Border.all(
                  color: _hover
                      ? p.accent.withValues(alpha: 0.5)
                      : Colors.transparent,
                ),
              ),
              child: Center(child: widget.child),
                ),
              ),
            ),
          ),
          ),
          ),
        ),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  final AuraPalette p;
  const _BrandMark({required this.p});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: p.accent,
        borderRadius: BorderRadius.circular(AuraRadius.xs),
      ),
      child: Center(
        child: Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(
            color: p.bg,
            borderRadius: BorderRadius.circular(1.5),
          ),
        ),
      ),
    );
  }
}

/// 左栏收起/展开按钮：实体化（浮层面板底 + hairline 边 + 常亮箭头），
/// 保证在 rail 空白背景上"看得见、知道能点"。28×32，hover 提亮 + accent 描边。
class _RailToggle extends StatefulWidget {
  final bool collapsed;
  final VoidCallback onTap;
  const _RailToggle({required this.collapsed, required this.onTap});

  @override
  State<_RailToggle> createState() => _RailToggleState();
}

class _RailToggleState extends State<_RailToggle> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    DebugTrace.instance.registerControl('shell.railToggle', kind: 'railToggle');
    return Tooltip(
      message: widget.collapsed
          ? l10nOf(context).railExpandTip
          : l10nOf(context).railCollapseTip,
      child: Semantics(
        button: true,
        label: widget.collapsed
            ? l10nOf(context).railExpandTip
            : l10nOf(context).railCollapseTip,
        child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _down = false;
        }),
        // 同电源按钮：Builder 给出带 key 的 GestureDetector 自己的 context。
        child: Builder(
          builder: (toggleCtx) => GestureDetector(
            key: const ValueKey<String>('shell.railToggle'),
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapUp: (_) => setState(() => _down = false),
            onTapCancel: () => setState(() => _down = false),
            onTap: () {
              DebugTrace.instance.controlHit(
                'shell.railToggle',
                context: toggleCtx,
                widget: 'railToggle',
                section: 'shell',
                label: widget.collapsed ? 'expand' : 'collapse',
                value: !widget.collapsed,
              );
              widget.onTap();
            },
            child: SizedBox(
              width: context.touchTargetAtLeast(28),
              height: context.touchTargetAtLeast(32),
              child: Center(
                child: AnimatedScale(
              duration: AuraDur.instant,
              scale: _down ? 0.92 : 1.0,
              child: AnimatedContainer(
                duration: AuraDur.fast,
                width: 28,
                height: 32,
                decoration: BoxDecoration(
                  // 收起态按钮悬浮在 rail 空白上，用浮层面板色 + 边框做出"实体感"
                  color: _hover ? hoverOn(p, alpha: 0.10) : p.panelRaised,
                  borderRadius: BorderRadius.circular(AuraRadius.sm),
                  border: Border.all(
                    color: _hover
                        ? p.accent.withValues(alpha: 0.6)
                        : p.hairline,
                    width: 1,
                  ),
                ),
                child: Icon(
                  widget.collapsed
                      ? Icons.chevron_right_rounded
                      : Icons.chevron_left_rounded,
                  size: 20,
                  color: _hover ? p.accent : p.text,
                ),
              ),
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool collapsed;
  const _NavItem({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.collapsed = false,
  });

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final fg = widget.selected ? p.accent : (_hover ? p.text : p.textDim);
    // 悬停底色与面板同 RGB、只动 alpha：避免 Colors.transparent（透明黑）插值到
    // 不透明浅色时，中途合成出一层灰（浅色主题「先灰后白」）。
    final hoverBg = hoverOn(p, alpha: 0.045);
    // 构建期按录制 id 登记（与下方 controlHit 同源），没点到的导航项也进分母。
    DebugTrace.instance.registerControl(
      _traceIdFromKey(widget.key, 'nav.${widget.label}'),
      kind: 'navRail',
    );
    // UX-SHELL-14/15：语义（按钮+选中+标签）、键盘激活、收起态 tooltip。
    final item = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          // 几何上报（2026-12-07 S2）：此处的 context 是 _NavItemState 的
          // build context，findRenderObject() 拿到的正是这个导航项自身的
          // RenderBox——回调闭包外层那个 context 拿不到（它属于整条导航栏）。
          DebugTrace.instance.controlHit(
            _traceIdFromKey(widget.key, 'nav.${widget.label}'),
            context: context,
            widget: 'navRail',
            section: 'shell',
            label: widget.label,
          );
          widget.onTap();
        },
        child: AnimatedContainer(
          duration: AuraDur.fast,
          curve: AuraCurve.standard,
          height: context.touchTargetAtLeast(AuraSize.navItemH, 48),
          decoration: BoxDecoration(
            color: widget.selected
                ? p.accent.withValues(alpha: 0.10)
                : (_hover ? hoverBg : hoverBg.withValues(alpha: 0)),
            borderRadius: BorderRadius.circular(AuraRadius.sm),
          ),
          // 2026-12-16：rail 从折叠(48)展开到 184 的动画期间，外框宽度
          // 还在 32~184 之间，但 `collapsed` 已变 false → 这里已切到
          // 「带文字的展开态 Row」（需要 ≥ ~100px 宽）。动画帧上会溢出
          // 报 RenderFlex overflow（此前从不溢出是因为折叠态点不到
          // 展开入口，所以从未走过这条路径）。
          // 修法：用 LayoutBuilder 按**当前可用宽度**决定画法——
          // 约束不够（动画中途）就仍画图标，够宽后才画文字。
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final showLabel = !widget.collapsed &&
                  constraints.maxWidth >= AuraSize.railW * 0.80;
              return showLabel
                  ? Row(
                      children: [
                        // 选中指示条（伸缩动画）
                        AnimatedContainer(
                          duration: AuraDur.base,
                          curve: AuraCurve.emphasized,
                          width: 3,
                          height: widget.selected ? 18 : 0,
                          decoration: BoxDecoration(
                            color: p.accent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: AuraSpace.md - 1),
                        Icon(
                          widget.selected ? widget.activeIcon : widget.icon,
                          size: AuraSize.navIcon,
                          color: fg,
                        ),
                        const SizedBox(width: AuraSpace.md - 2),
                        Expanded(
                          child: AnimatedDefaultTextStyle(
                            duration: AuraDur.fast,
                            // 字体族必须显式带（DefaultTextStyle 是替换而非合并：
                            // 漏掉 fontFamily 会让中文回退到系统字体，与全站不一致）
                            style: TextStyle(
                              fontFamily: 'AuraDisplay',
                              fontFamilyFallback: kBodyCjkFallback,
                              fontSize: 13,
                              fontWeight: widget.selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: fg,
                            ),
                            child: Text(
                              widget.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: AuraSpace.sm),
                      ],
                    )
                  : Center(
                      child: Icon(
                        widget.selected ? widget.activeIcon : widget.icon,
                        size: AuraSize.navIcon,
                        color: fg,
                      ),
                    );
            },
          ),
        ),
      ),
    );
    final semantic = Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: item,
      ),
    );
    return widget.collapsed
        ? Tooltip(message: widget.label, child: semantic)
        : semantic;
  }
}

/* ==================== 顶栏（常驻状态） ==================== */

class _TopBar extends StatelessWidget {
  final AppModel model;
  final AppPage selectedPage;
  final VoidCallback onCycleTheme;
  final VoidCallback onOpenSettings;

  /// 插件页入口（窄屏专用：宽屏走左栏）。null = 本平台没有插件宿主，
  /// 整颗图标不出现（Android/iOS/macOS 现状）。
  final VoidCallback? onOpenPlugins;

  const _TopBar({
    required this.model,
    required this.selectedPage,
    required this.onCycleTheme,
    required this.onOpenSettings,
    this.onOpenPlugins,
  });

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    // 窄屏顶栏只保留紧凑状态徽标；完整 MasterStatusConsole 在 360px
    // 会与主题/设置按钮挤爆（2026-11-20 P1 实测溢出 15px）。
    final compact = context.isMobile;
    // [用户裁定 2026-12-03] 窄屏把引擎状态徽标单独左对齐，右侧只留操作图标；
    // 宽屏仍由 Spacer 把「状态控制台 + 操作图标」整组推到右边，布局不变。
    final actions = <Widget>[
      // 插件页在窄屏没有底栏位，改由这里进入（[用户裁定 2026-12-03]：
      // 手机端用户极少用插件、Android 本就不支持）。选中态用 accent
      // 区分「这是一页」而非一次性动作。
      if (onOpenPlugins != null && compact) ...[
        _IconAction(
          key: const ValueKey<String>('shell.topAction.plugins'),
          icon: selectedPage == AppPage.plugins
              ? Icons.extension
              : Icons.extension_outlined,
          tooltip: l.navPlugins,
          selected: selectedPage == AppPage.plugins,
          onTap: onOpenPlugins!,
        ),
        SizedBox(width: compact ? AuraSpace.xs : AuraSpace.sm),
      ],
      // [用户裁定 2026-11-30] 预设入口常驻顶栏：随处点开预设
      // 面板（原效果器页底部常驻卡片已迁出），不再需要滚到底。
      _IconAction(
        key: const ValueKey<String>('shell.topAction.presets'),
        icon: Icons.bookmarks_outlined,
        tooltip: l.presetTitle,
        onTap: () => showPresetSheet(context, model),
      ),
      SizedBox(width: compact ? AuraSpace.xs : AuraSpace.sm),
      // [用户裁定 2026-12-03] 窄屏去掉配色快切：按钮太多，且设置→外观
      // 有全套主题可选；宽屏不受影响。
      if (!compact) ...[
        // UX-SHELL-19：tooltip 带当前主题名，连点不迷路。
        ListenableBuilder(
          listenable: model,
          builder: (_, _) => _IconAction(
            key: const ValueKey<String>('shell.topAction.theme'),
            icon: Icons.palette_outlined,
            tooltip:
                '${l.themeSwitchTip} · ${switch (model.themeId) {
                  AuraThemeId.auraDark => l.themeAuraDark,
                  AuraThemeId.auraLight => l.themeAuraLight,
                  AuraThemeId.aurora => l.themeAurora,
                }}',
            onTap: onCycleTheme,
          ),
        ),
        const SizedBox(width: AuraSpace.sm),
      ],
      _IconAction(
        key: const ValueKey<String>('shell.topAction.settings'),
        icon: Icons.settings_outlined,
        tooltip: l.navSettings,
        onTap: onOpenSettings,
      ),
    ];
    final stateBadge = ListenableBuilder(
      listenable: model,
      builder: (_, _) => StateBadge(
        engineState: model.engineState,
        // 与主电源（model.powerOn）严格相反：主电源灭则顶栏显旁路，主电源亮则显处理中/空闲。
        bypass: !model.powerOn,
        live: model.liveSpectrum || model.systemFxAttached,
      ),
    );
    final statusConsole = ListenableBuilder(
      listenable: model,
      builder: (_, _) => MasterStatusConsole(
        engineState: model.engineState,
        bypass: !model.powerOn,
        live: model.liveSpectrum || model.systemFxAttached,
        latencyMs: model.latencyMs,
        onToggleBypass: () => model.togglePower(),
        onRefreshLatency: () => model.refreshAllComponentLatencies(),
      ),
    );

    return SizedBox(
      height: AuraSize.topBarH,
      child: Center(
        heightFactor: 1.0,
        child: Padding(
          // 顶栏贴边：不用内容区的 pageX/contentMaxW（超宽屏下两边会空出一大截），
          // 组件右对齐，左右只留 rowGap。
          padding: const EdgeInsets.symmetric(horizontal: AuraSpace.rowGap),
          child: Row(
            children: [
              if (compact) ...[
                stateBadge,
                const Spacer(),
                ...actions,
              ] else ...[
                const Spacer(),
                statusConsole,
                const SizedBox(width: AuraSpace.sm),
                ...actions,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 图标动作按钮：视觉药丸 32×32；触屏命中区 48×48（R7）
class _IconAction extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  /// 选中态（当前停在该页）：图标用 accent，证明它是个页面入口。
  final bool selected;

  const _IconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  @override
  State<_IconAction> createState() => _IconActionState();
}

class _IconActionState extends State<_IconAction> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // R7：触屏命中区 48（视觉药丸仍 32）；指针保持 32 紧凑排布。
    final hit = context.usesTouchInput ? 48.0 : 32.0;
    // 同 _NavItem：避免透明黑 → 不透明浅色插值在浅色主题闪灰。
    final hoverBg = hoverOn(p, alpha: 0.07);
    // 构建期按录制 id 登记（与下方 controlHit 同源），没点到的入口也进分母。
    DebugTrace.instance.registerControl(
      _traceIdFromKey(widget.key, 'shell.topAction.${widget.tooltip}'),
      kind: 'iconAction',
    );
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: widget.tooltip,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap();
                return null;
              },
            ),
          },
          child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _down = false;
        }),
        child: GestureDetector(
          // opaque：整块命中区可点——透明底色（未 hover）时也必须能点
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          onTap: () {
            // 顶栏图标动作统一在此上报（S2）：预设/主题/设置/插件四个入口
            // 都走 _IconAction，一处接入即全覆盖。四个入口都带稳定 ValueKey
            // （shell.topAction.<name>）；tooltip 只作没有 key 时的兜底。
            DebugTrace.instance.controlHit(
              _traceIdFromKey(widget.key, 'shell.topAction.${widget.tooltip}'),
              context: context,
              widget: 'iconAction',
              section: 'shell',
              label: widget.tooltip,
            );
            widget.onTap();
          },
          child: SizedBox(
            width: hit,
            height: hit,
            child: Center(
              child: AnimatedScale(
                duration: AuraDur.instant,
                scale: _down ? 0.92 : 1.0,
                child: AnimatedContainer(
                  duration: AuraDur.fast,
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? p.accent.withValues(alpha: 0.12)
                        : (_hover ? hoverBg : hoverBg.withValues(alpha: 0)),
                    borderRadius: BorderRadius.circular(AuraRadius.sm),
                  ),
                  child: Icon(
                    widget.icon,
                    size: 18,
                    color: widget.selected
                        ? p.accent
                        : (_hover ? p.text : p.textDim),
                  ),
                ),
              ),
            ),
          ),
          ),
        ),
        ),
      ),
    );
  }
}
