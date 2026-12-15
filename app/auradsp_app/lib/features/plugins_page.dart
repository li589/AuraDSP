/*
 * plugins_page.dart — AuraDSP 第三方插件中心（VST3 / CLAP 64位宿主）
 *
 * 升级功能：
 * 1. 双插槽独立架构（Slot 1 / Slot 2 并行挂载与管理）
 * 2. 原生 GUI 编辑器弹窗唤起（独立消息循环异步线程）
 * 3. VB 多总线按路插件（VB 模式总线下拉选路，打开该路插件界面逐路调节；
 *    预设存取功能已移除，各插件当前加载状态由 pluginMirror 完整保留）
 * 4. 可自定义插件检索目录（UI 配置、持久化 config.json、多目录聚合扫描）
 * 5. 全音效处理链插入阶段调整（Pre-DSP / Pre-Vendor / Post-Vendor / Post-Reverb / Post-Limiter）
 */

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/debug/debug_trace.dart';
import '../core/nav.dart';
import '../core/notice.dart';
import '../core/path_memory.dart';
import '../core/plugins/plugin_manager.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import '../platform/adapters.dart';
import '../platform/platform_profile.dart';
import '../ui/wheel_scroll.dart';
import '../ui/aura_choice_dialog.dart';
import 'chrome.dart';
import 'widgets.dart';

import '../core/error_sink.dart';
import 'plugins/plugin_scan_dirs_section.dart';
part 'plugins/plugins_slots.dart';
part 'plugins/plugins_hero.dart';
part 'plugins/plugins_list.dart';
part 'plugins/plugins_trace.dart';


/// UX-SET-03：路径中间省略——保留末两段（区分同名目录的关键），
/// 前段以 … 代替。Flutter TextOverflow 无 middle 档，故字符串层做。
String middleEllipsisPath(String path) {
  final parts = path.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).toList();
  if (parts.length <= 2) return path;
  return '…/${parts[parts.length - 2]}/${parts.last}';
}

class PluginsPage extends StatefulWidget {
  final AppModel model;
  const PluginsPage({super.key, required this.model});

  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> with WidgetsBindingObserver {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _deepScan = false;
  Timer? _statusTimer;
  // 预检超时弹框防重入：一次只弹一个，用户决定后再允许下一次。
  bool _showingProbeTimeout = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _searchCtrl.text = widget.model.pluginManager.searchQuery;
    _startStatusTimer();
    // 2026-12-10：监听预检超时待决请求，收到就弹基础选择框让用户决定
    // 「仍要尝试/取消」。pendingProbeTimeout 在主类 pluginManager 上，
    // 状态层收到 isolate 的 pluginProbeTimeout 事件后写入并 notify。
    widget.model.pluginManager.addListener(_onPluginManagerChanged);
  }

  /// 检查是否有待决的预检超时请求；有则弹基础选择框（防重入）。
  void _onPluginManagerChanged() {
    if (!mounted) return;
    final req = widget.model.pluginManager.pendingProbeTimeout;
    if (req == null || _showingProbeTimeout) return;
    _showingProbeTimeout = true;
    // 延到帧后弹框：避免在 notifyListeners 期间同步 push 路由。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _showingProbeTimeout = false;
        return;
      }
      final l = l10nOf(context);
      final choice = await showAuraChoiceDialog<bool>(
        context: context,
        icon: Icons.hourglass_bottom_rounded,
        title: l.pluginProbeTimeoutTitle,
        message: l.pluginProbeTimeoutBody,
        actions: [
          AuraChoiceAction(label: l.dlgCancel, value: false),
          AuraChoiceAction(
            label: l.pluginProbeTimeoutRetry,
            value: true,
            primary: true,
          ),
        ],
      );
      final mgr = widget.model.pluginManager;
      // APP2-12: 只清自己这条，弹框期间到达的新请求保留并接着弹。
      if (identical(mgr.pendingProbeTimeout, req)) {
        mgr.clearPendingProbeTimeout();
      }
      _showingProbeTimeout = false;
      if (choice == true && mounted) {
        final meta = mgr.findScannedPlugin(req.path, req.id);
        if (meta != null) {
          // 仍要尝试：跳过预检直接加载（skipProbe），避免再次超时死循环。
          mgr.loadPlugin(meta, slot: req.slot, skipProbe: true);
        } else {
          widget.model.postNotice(l.plugUnsupported,
              level: NoticeLevel.error);
        }
      }
      if (mounted && mgr.pendingProbeTimeout != null) {
        _onPluginManagerChanged();
      }
    });
  }

  void _startStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      // P0-1：IndexedStack 保活后本页离屏仍在树上——只在可见时轮询，
      // 否则每秒白跑 IPC + 通知（与最小化门控同一目的）。
      if (widget.model.visiblePage.value != AppPage.plugins) return;
      for (var i = 0; i < PluginManager.kMaxSlots; i++) {
        if (widget.model.pluginManager.isSlotActive(i)) {
          widget.model.pluginManager.refreshStatus(slot: i);
        }
      }
    });
  }

  // UI 争用缓解（2026-10-22）：窗口最小化/隐藏时暂停 status 轮询——
  // 用户实测「最小化 App 音频一卡一卡」，轮询的唤醒/IPC 与渲染恢复风暴
  // 叠加是可消因素；恢复可见即重启轮询。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      _statusTimer?.cancel();
      _statusTimer = null;
    } else {
      if (_statusTimer == null) _startStatusTimer();
    }
  }

  @override
  void dispose() {
    widget.model.pluginManager.removeListener(_onPluginManagerChanged);
    WidgetsBinding.instance.removeObserver(this);
    _statusTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _addCustomDirDialog(BuildContext context) async {
    final l = l10nOf(context);
    final dir = await AuraPathPickerDialog.show(
      context,
      title: l.plugAddDirTitle,
      prompt: l.plugAddDirPrompt,
      mode: ResourcePickMode.directory,
      memorySlot: PathMemory.slotLastPluginDir,
      confirmLabel: l.plugAddScan,
    );
    if (dir != null && dir.isNotEmpty) {
      widget.model.addPluginScanDir(dir);
      widget.model.pluginManager.scan(deep: _deepScan);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // A6-1：插件宿主能力经 PluginHostPort 统一声明，页面不再直接读平台布尔。
    // 非宿主平台渲染占位提示，避免下发无意义的扫描/挂载命令。
    if (!PlatformAdapters.instance.pluginHost.capabilities.supported) {
      return PageScaffold(
        title: l10nOf(context).plugTitle,
        children: [
          SectionCard(
            child: Row(
              children: [
                Icon(Icons.extension_off_rounded, size: 20, color: p.textDim),
                const SizedBox(width: AuraSpace.md),
                Expanded(
                  child: Text(
                    l10nOf(context).plugUnsupported,
                    style: labelOf(p, color: p.textDim),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) {
        // BUGFIX（2026-10-22）：manager/currentSlot 必须在 builder 闭包内读取。
        // 原实现把 `final currentSlot = manager.selectedSlot` 放在外层
        // State.build 作用域——ListenableBuilder 重建时只重跑 builder 闭包，
        // 而闭包捕获的是上一次外层 build 的变量绑定，currentSlot 永远冻结
        // 在初始值 0。后果：切槽后 Hero 卡始终显示槽 1 的插件（tab 高亮
        // 正常——_SlotSelectorBar 内部直接读 manager，是新鲜值）；列表
        // 「载入到槽 N」/卸载永远落到槽 0，每次挂载都把槽 1 的插件挤掉。
        // AppModel 已通过 pluginManager.addListener(notifyListeners) 转发
        // manager 通知（builder 会随 selectSlot 重建），缺的只是新鲜读取。
        final manager = widget.model.pluginManager;
        final currentSlot = manager.selectedSlot;
        final l = l10nOf(context);
        // 2026-12-04（用户裁定，窄屏）：深度遍历 / 扫描 / 搜索归入同一
        // 控制层，分类药丸独立一层；只有极窄时才逐项换行。
        final deepRow = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _PlugTraced(
              id: 'plug.page.deepScan',
              widget: 'checkbox',
              label: l.plugDeepScan,
              builder: (_, report) => Checkbox(
                value: _deepScan,
                onChanged: manager.isScanning
                    ? null
                    : (v) {
                    report(v ?? false);
                    setState(() => _deepScan = v ?? false);
                  },
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            Flexible(
              // UX-SET-14：标签文字可点，与复选框同行为。
              child: InkWell(
                onTap: manager.isScanning
                    ? null
                    : () => setState(() => _deepScan = !_deepScan),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    l.plugDeepScan,
                    style: captionOf(p),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            InfoBadge(message: l.plugScanNoVerify),
          ],
        );
        final scanBtn = _PlugTraced(
          id: 'plug.page.scan',
          label: manager.isScanning ? l.plugScanning : l.plugScan,
          builder: (_, report) => ElevatedButton.icon(
            onPressed: manager.isScanning
                ? null
                : () {
                    report();
                    manager.scan(deep: _deepScan);
                  },
            icon: manager.isScanning
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 16),
            label: Text(manager.isScanning ? l.plugScanning : l.plugScan),
            style: ElevatedButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.accentContrast,
              padding: const EdgeInsets.symmetric(
                horizontal: AuraSpace.md,
                vertical: AuraSpace.xs,
              ),
              visualDensity: VisualDensity.compact,
            ),
          ),
        );
        // UX-SET-29：搜索非空时返回先清空搜索，不直接退出。
        return PopScope(
          canPop: _searchCtrl.text.isEmpty,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              _searchCtrl.clear();
              manager.setSearchQuery('');
              setState(() {});
            }
          },
          child: PageScaffold(
          title: l10nOf(context).plugTitle,
          children: [
            // 0. 插槽选择器（Slot 1 / Slot 2 并行管理）
            _SlotSelectorBar(
              manager: manager,
              onSelectSlot: (slot) => manager.selectSlot(slot),
            ),

            // 1. 当前选中挂载插槽 Hero 卡片
            _ActivePluginHero(
              model: widget.model,
              manager: manager,
              slot: currentSlot,
            ),

            // 2. 插件扫描目录管理（2026-10-28：多选列表 + 内置目录）
            // 二期阶段二（2026-11-02）：Linux 宿主已转正（进程内），
            // 目录管理恢复展示；一期 D-7 的隐藏条件随之解除。页面级
            // 的不可用占位仍由 PluginHostPort 能力统一把关。
            PluginScanDirsSection(
              model: widget.model,
              onAddDir: () => _addCustomDirDialog(context),
              onRescan: () => manager.scan(deep: _deepScan),
            ),

            // 3. 插件库与扫描控制中心
            SectionCard(
              title: l10nOf(context).plugLibTitle,
              // 宽屏：动作区留在标题行；窄屏动作区移入内容区，
              // 与搜索框组成同一控制层（2026-12-04 用户裁定）。
              trailing: context.isCompactWidth
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        deepRow,
                        const SizedBox(width: AuraSpace.sm),
                        scanBtn,
                      ],
                    ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // C2：扫描进行中 → Android 风格水平进度条 + 进度读数
                  if (manager.isScanning) ...[
                    AuraScanProgress(
                      done: manager.scanDone,
                      total: manager.scanTotal,
                    ),
                    const SizedBox(height: AuraSpace.xs),
                    Text(
                      manager.scanTotal > 0
                          ? l10nOf(context).plugScanProgressCount(
                              manager.scanDone,
                              manager.scanTotal,
                              manager.scanFound,
                            )
                          : l10nOf(context).plugScanPreparing,
                      style: monoOf(p, size: 11, color: p.textDim),
                    ),
                    const SizedBox(height: AuraSpace.sm),
                  ],
                  // 搜索栏与分类药丸
                  Builder(
                    builder: (ctx) {
                      final searchBox = Container(
                        // UX-SET-15：搜索框高触屏抬到 44。
                        height: context.touchTargetAtLeast(38),
                        decoration: BoxDecoration(
                          color: p.panelRaised,
                          borderRadius: BorderRadius.circular(AuraRadius.sm),
                          border: Border.all(color: p.hairline),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 18,
                              color: p.textDim,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _searchCtrl,
                                style: labelOf(p),
                                decoration: InputDecoration(
                                  hintText: l.plugSearchHint,
                                  hintStyle: captionOf(p),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                                onChanged: (val) {
                                  manager.setSearchQuery(val);
                                  setState(() {});
                                },
                              ),
                            ),
                            if (_searchCtrl.text.isNotEmpty)
                              _PlugTraced(
                                id: 'plug.page.searchClear',
                                builder: (_, report) => Semantics(
                                  button: true,
                                  label: l.setUxClearSearch,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      report();
                                      _searchCtrl.clear();
                                      manager.setSearchQuery('');
                                      setState(() {});
                                    },
                                    // UX-SET-15：清除钮命中抬到 44。
                                    child: SizedBox(
                                      width: context.touchTargetAtLeast(24),
                                      height: context.touchTargetAtLeast(24),
                                      child: Center(
                                        child: Icon(
                                          Icons.clear_rounded,
                                          size: 16,
                                          color: p.textDim,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                      // 分类药丸：单行横向滚动；桌面也允许鼠标拖动，
                      // 与标签页的拖动切换手感一致。
                      final pills = ScrollConfiguration(
                        behavior: ScrollConfiguration.of(ctx).copyWith(
                          dragDevices: {
                            PointerDeviceKind.touch,
                            PointerDeviceKind.mouse,
                            PointerDeviceKind.trackpad,
                            PointerDeviceKind.stylus,
                          },
                        ),
                        // UX-SET-24：右缘渐隐暗示药丸可横滑。
                        child: ShaderMask(
                          shaderCallback: (rect) => const LinearGradient(
                            colors: [Colors.white, Colors.white, Colors.transparent],
                            stops: [0.0, 0.92, 1.0],
                          ).createShader(rect),
                          blendMode: BlendMode.dstIn,
                          child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: _FilterPills(
                            selected: manager.filterFormat,
                            countAll: manager.countAll,
                            countVst3: manager.countVst3,
                            countClap: manager.countClap,
                            countVst2: manager.countVst2,
                            countAu: manager.countAu,
                            countLv2: manager.countLv2,
                            onSelect: (fmt) => manager.setFilterFormat(fmt),
                          ),
                          ),
                        ),
                      );
                      if (!context.isCompactWidth) {
                        return Row(
                          children: [
                            Expanded(child: searchBox),
                            const SizedBox(width: AuraSpace.md),
                            // 宽屏维持原布局：药丸贴右并可横向滚动。
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: MediaQuery.sizeOf(context).width > 700
                                    ? MediaQuery.sizeOf(context).width * 0.7
                                    : MediaQuery.sizeOf(context).width * 0.6,
                              ),
                              child: pills,
                            ),
                          ],
                        );
                      }
                      // 窄屏：搜索 - 扫描 - 深度遍历同层；分类药丸独立一层。
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LayoutBuilder(
                            builder: (_, c) {
                              if (c.maxWidth >= 430) {
                                return Row(
                                  children: [
                                    Expanded(child: searchBox),
                                    const SizedBox(width: AuraSpace.sm),
                                    scanBtn,
                                    const SizedBox(width: AuraSpace.sm),
                                    deepRow,
                                  ],
                                );
                              }
                              if (c.maxWidth >= 330) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    searchBox,
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        scanBtn,
                                        const Spacer(),
                                        deepRow,
                                      ],
                                    ),
                                  ],
                                );
                              }
                              // 极窄：三项各自单成一行。
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  searchBox,
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: scanBtn,
                                  ),
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: deepRow,
                                  ),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 8),
                          pills,
                        ],
                      );
                    },
                  ),

                  if (manager.lastError != null) ...[
                    const SizedBox(height: AuraSpace.sm),
                    Container(
                      padding: const EdgeInsets.all(AuraSpace.sm),
                      decoration: BoxDecoration(
                        color: p.error.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        border: Border.all(
                          color: p.error.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 16,
                            color: p.error,
                          ),
                          const SizedBox(width: AuraSpace.sm),
                          Expanded(
                            child: Text(
                              manager.lastError!,
                              style: captionOf(p, color: p.error),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  if (manager.lastNotice != null) ...[
                    const SizedBox(height: AuraSpace.sm),
                    Container(
                      padding: const EdgeInsets.all(AuraSpace.sm),
                      decoration: BoxDecoration(
                        color: p.warning.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        border: Border.all(
                          color: p.warning.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: p.warning,
                          ),
                          const SizedBox(width: AuraSpace.sm),
                          Expanded(
                            child: Text(
                              manager.lastNotice!,
                              style: captionOf(p, color: p.warning),
                            ),
                          ),
                          IconButton(
                            onPressed: manager.clearNotice,
                            icon: Icon(
                              Icons.close_rounded,
                              size: 14,
                              color: p.warning,
                            ),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            // UX-SET-16：通知关闭钮命中抬到 44。
                            tooltip: l.setUxClose,
                            constraints: BoxConstraints(
                              minWidth: context.touchTargetAtLeast(24),
                              minHeight: context.touchTargetAtLeast(24),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: AuraSpace.md),

                  // 插件列表内容（支持加载到当前选中插槽）
                  _PluginListView(
                    manager: manager,
                    slot: currentSlot,
                    onLoad: (plugin) =>
                        manager.loadPlugin(plugin, slot: currentSlot),
                    onUnload: () => manager.unloadPlugin(slot: currentSlot),
                  ),
                ],
              ),
            ),
          ],
          ),
        );
      },
    );
  }
}
