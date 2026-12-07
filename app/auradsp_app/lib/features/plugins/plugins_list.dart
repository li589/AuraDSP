// part of plugins_page.dart —— P1 按区拆分，纯搬运零改行。
part of '../plugins_page.dart';
class _FilterPills extends StatelessWidget {
  final String selected;
  final int countAll;
  final int countVst3;
  final int countClap;
  final int countVst2;
  final int countAu;
  final int countLv2;
  final ValueChanged<String> onSelect;

  const _FilterPills({
    required this.selected,
    required this.countAll,
    required this.countVst3,
    required this.countClap,
    this.countVst2 = 0,
    this.countAu = 0,
    this.countLv2 = 0,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);

    Widget pill(String id, String label, int count, {bool comingSoon = false}) {
      final isSel = selected == id;
      final body = GestureDetector(
        onTap: () => onSelect(id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: isSel ? p.accent.withValues(alpha: 0.15) : p.panelRaised,
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            border: Border.all(
              color: isSel ? p.accent : p.hairline,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
                  color: isSel ? p.accent : p.text,
                ),
              ),
              const SizedBox(width: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: isSel ? p.accent : p.hairline,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: isSel ? p.accentContrast : p.textDim,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (!comingSoon) return body;
      // 预留格式（AU/LV2）：按钮可见、灰显、不可点——扫描/挂载驱动
      // 尚未实现，悬停给出明确说明。（VST2 已于 2026-11-03 解禁。）
      return Tooltip(
        message: l10nOf(context).plugFormatSoon,
        child: Opacity(opacity: 0.45, child: IgnorePointer(child: body)),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        pill('all', l10nOf(context).plugFilterAll, countAll),
        const SizedBox(width: 6),
        pill('vst3', 'VST3', countVst3),
        const SizedBox(width: 6),
        pill('clap', 'CLAP', countClap),
        const SizedBox(width: 6),
        pill('vst2', 'VST2', countVst2),
        if (PlatformProfile.os == 'macos') ...[
          const SizedBox(width: 6),
          pill('au', 'AU', countAu, comingSoon: true),
        ],
        const SizedBox(width: 6),
        pill('lv2', 'LV2', countLv2, comingSoon: true),
      ],
    );
  }
}

/// 插件列表视图
///
/// 2026-10-28：厂商分组可折叠；列表固定最大高度 + 滚动条，并用
/// [AuraWheelScrollScope] 独占滚轮（列表可滚时不再带动整页）。
class _PluginListView extends StatefulWidget {
  final PluginManager manager;
  final int slot;
  final ValueChanged<PluginMetadata> onLoad;
  final VoidCallback onUnload;

  const _PluginListView({
    required this.manager,
    required this.slot,
    required this.onLoad,
    required this.onUnload,
  });

  @override
  State<_PluginListView> createState() => _PluginListViewState();
}

class _PluginListViewState extends State<_PluginListView> {
  final ScrollController _scrollCtrl = ScrollController();

  /// 折叠的厂商分组（键 = PluginManager.pluginGroups 的键，空串 = 未知厂商）。
  final Set<String> _collapsed = <String>{};

  /// 折叠的包裹（键 = bundle path）。与厂商分组分开记账：两者层级不同，
  /// 共用一份会让折叠状态互相污染。
  final Set<String> _collapsedBundles = <String>{};

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.manager;
    final slot = widget.slot;
    final onLoad = widget.onLoad;
    final onUnload = widget.onUnload;
    final p = paletteOf(context);
    final groups = manager.pluginGroups;

    if (manager.plugins.isEmpty) {
      // 扫描中且尚无结果 → 动画占位（用户 2026-10-28 要求）；非扫描态才
      // 显示「没有插件」空态，避免扫到一半闪空文案。
      if (manager.isScanning) return const _ScanningPlaceholder();
      return Container(
        height: 180,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off_rounded, size: 36, color: p.textDim),
            const SizedBox(height: AuraSpace.sm),
            Text(l10nOf(context).plugNoPlugins, style: sectionOf(p)),
            const SizedBox(height: AuraSpace.xs),
            Text(
              l10nOf(context).plugNoPluginsHint,
              style: captionOf(p),
            ),
          ],
        ),
      );
    }

    if (groups.isEmpty) {
      return Container(
        height: 140,
        alignment: Alignment.center,
        child: Text(l10nOf(context).plugNoMatch, style: captionOf(p)),
      );
    }

    // 打平为「厂商头 + 包裹头 + 插件行」序列，保持 ListView 懒构建。
    // 一包多插件（P2，2026-12-07）：同一 path 且 id 互不相同的多条聚成一个
    // 包裹，**嵌在所属厂商组内**——厂商分组是顶层语义，包裹是组内语义，
    // 两者视觉与操作都不同（包裹头没有挂载按钮）。
    final rows = <_PluginRow>[];
    groups.forEach((vendor, plugins) {
      final collapsed = _collapsed.contains(vendor);
      rows.add(_PluginRow.header(vendor, plugins.length));
      if (collapsed) return;

      final byPath = <String, List<PluginMetadata>>{};
      for (final pl in plugins) {
        byPath.putIfAbsent(pl.path, () => <PluginMetadata>[]).add(pl);
      }
      for (final entry in byPath.entries) {
        final list = entry.value;
        // 判据是 id 互不相同：同 path 同 id 的重复条目属扫描去重没吸干净的
        // 脏数据，不该显示成"包里有两个插件"。
        final distinctIds = list.map((e) => e.id).toSet().length;
        if (list.length <= 1 || distinctIds <= 1) {
          rows.add(_PluginRow.item(list.first));
          continue;
        }
        final key = entry.key;
        rows.add(_PluginRow.bundle(key, _bundleDisplayName(list), list.length));
        if (!_collapsedBundles.contains(key)) {
          rows.addAll(list.map((e) => _PluginRow.item(e, nested: true)));
        }
      }
    });

    return Container(
      constraints: const BoxConstraints(maxHeight: 460),
      child: ScrollTrap(
        child: Scrollbar(
        controller: _scrollCtrl,
        // 系统原控件行为：滚动时出现，停手后延时自动淡出。
        child: ListView.builder(
            controller: _scrollCtrl,
            physics: const AuraListScrollPhysics(),
            shrinkWrap: true,
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              if (row.header) {
                return _VendorHeader(
                  vendor: row.vendor,
                  count: row.vendorCount,
                  collapsed: _collapsed.contains(row.vendor),
                  onTap: () => setState(() {
                    if (!_collapsed.remove(row.vendor)) {
                      _collapsed.add(row.vendor);
                    }
                  }),
                );
              }
              if (row.bundleHeader) {
                return _BundleHeader(
                  name: row.bundleName,
                  count: row.bundleCount,
                  collapsed: _collapsedBundles.contains(row.bundleKey),
                  onTap: () => setState(() {
                    if (!_collapsedBundles.remove(row.bundleKey)) {
                      _collapsedBundles.add(row.bundleKey);
                    }
                  }),
                );
              }
              final plugin = row.plugin!;
          // 一包多插件（2026-12-07 B1）：同 bundle 的条目共享 path，只有 id
          // （VST3 class cid / CLAP descriptor id）不同。只比 path 会让挂载
          // 其中一个时整包条目全部显示已挂载、卸载时全卸；这里改用
          // PluginMetadata 自带的相等性（path + id，plugin_models.dart:128）。
          final isLoadedInThisSlot = manager.isSlotActive(slot) &&
              manager.getSlotPlugin(slot) == plugin;

          int? loadedInOtherSlot;
          for (var s = 0; s < PluginManager.kMaxSlots; s++) {
            if (s != slot &&
                manager.isSlotActive(s) &&
                manager.getSlotPlugin(s) == plugin) {
              loadedInOtherSlot = s;
              break;
            }
          }

          // 诚实状态（2026-10-22）：已挂载时显示该槽实际生效/旁路态。
          String? mountState;
          if (isLoadedInThisSlot) {
            mountState = manager.isSlotBypassed(slot) ? 'bypassed' : 'active';
          } else if (loadedInOtherSlot != null) {
            mountState = manager.isSlotBypassed(loadedInOtherSlot)
                ? 'bypassed'
                : 'active';
          }
          return _PluginListItem(
            plugin: plugin,
            slot: slot,
            isLoadedInThisSlot: isLoadedInThisSlot,
            loadedInOtherSlot: loadedInOtherSlot,
            mountState: mountState,
            onLoad: () => onLoad(plugin),
            onUnload: onUnload,
            busy: manager.isSlotBusy(slot),
            nested: row.nested,
          );
            },
          ),
      ),
      ),
    );
  }
}

/// 列表行（厂商头 / 插件项）的中性载体。
class _PluginRow {
  final bool header;

  /// 包裹头（一包多插件，P2 2026-12-07）：**嵌在厂商分组内**，头行只表明
  /// "这是一个包，含 N 个插件"，右侧没有挂载按钮——挂载是子项的粒度。
  final bool bundleHeader;
  final String vendor;
  final int vendorCount;
  final PluginMetadata? plugin;

  /// 包裹键（= bundle 的 path）与展示名，仅 bundleHeader 行使用。
  final String bundleKey;
  final String bundleName;
  final int bundleCount;

  /// 包裹内的子项：渲染时左缩进，与厂商分组的"整段列表"层级区分开。
  final bool nested;

  const _PluginRow._({
    this.header = false,
    this.bundleHeader = false,
    this.vendor = '',
    this.vendorCount = 0,
    this.plugin,
    this.bundleKey = '',
    this.bundleName = '',
    this.bundleCount = 0,
    this.nested = false,
  });

  factory _PluginRow.header(String vendor, int count) =>
      _PluginRow._(header: true, vendor: vendor, vendorCount: count);

  factory _PluginRow.bundle(String key, String name, int count) => _PluginRow._(
        bundleHeader: true,
        bundleKey: key,
        bundleName: name,
        bundleCount: count,
      );

  factory _PluginRow.item(PluginMetadata p, {bool nested = false}) =>
      _PluginRow._(header: false, plugin: p, nested: nested);
}

/// 包裹的展示名：优先插件自报名（`bundleName`，CLAP descriptor 的自报名 /
/// VST3 的 bundle 名），为空时回退到文件名去扩展名。
String _bundleDisplayName(List<PluginMetadata> group) {
  for (final p in group) {
    final n = p.bundleName.trim();
    if (n.isNotEmpty) return n;
  }
  if (group.isEmpty) return '';
  final base = group.first.path.split(RegExp(r'[\\/]')).last;
  final dot = base.lastIndexOf('.');
  return dot > 0 ? base.substring(0, dot) : base;
}

/// 包裹头（一包多插件，P2 2026-12-07）。
///
/// 与厂商分组头的区别（业主 2026-12-07 要求"形式、设计和含义区别于厂商分组"）：
///   - 嵌在厂商组内、左缩进对齐子项，不是顶层分组；
///   - 名称是插件自报名或文件名，不是厂商；
///   - **右侧没有挂载按钮**——挂载是子项的粒度，头行只负责折叠与展示条数；
///   - 容器带浅底 + 左侧竖线，与厂商头的"纯标题"样式区分。
class _BundleHeader extends StatelessWidget {
  final String name;
  final int count;
  final bool collapsed;
  final VoidCallback onTap;

  const _BundleHeader({
    required this.name,
    required this.count,
    required this.collapsed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Padding(
      padding: const EdgeInsets.only(left: 22, right: 4, top: 2, bottom: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
          decoration: BoxDecoration(
            color: p.panelRaised.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            border: Border(
              left: BorderSide(
                color: p.accent.withValues(alpha: 0.45),
                width: 2,
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(
                collapsed
                    ? Icons.chevron_right_rounded
                    : Icons.expand_more_rounded,
                size: 15,
                color: p.textDim,
              ),
              const SizedBox(width: 4),
              Icon(Icons.inventory_2_outlined, size: 13, color: p.textDim),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.text,
                  ),
                ),
              ),
              Text('$count', style: monoOf(p, size: 10, color: p.textDim)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 厂商分组头：字典序由 PluginManager.pluginGroups 保证；空厂商显示
/// 「未知厂商」（l10n），不抢占排头。
class _VendorHeader extends StatelessWidget {
  final String vendor;
  final int count;
  final bool collapsed;
  final VoidCallback onTap;

  const _VendorHeader({
    required this.vendor,
    required this.count,
    required this.collapsed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final label = vendor.isEmpty ? l10nOf(context).plugUnknownVendor : vendor;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AuraRadius.sm),
      child: Padding(
      padding: const EdgeInsets.fromLTRB(2, AuraSpace.sm, 2, AuraSpace.xs),
      child: Row(
        children: [
          Icon(
            collapsed
                ? Icons.chevron_right_rounded
                : Icons.expand_more_rounded,
            size: 16,
            color: p.textDim,
          ),
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: p.textDim,
                letterSpacing: 0.3,
              ),
            ),
          ),
          Text('$count', style: monoOf(p, size: 10, color: p.textDim)),
        ],
      ),
      ),
    );
  }
}

/// 扫描中的动画占位（呼吸透明度 + 提示文案），替代「扫到一半空列表闪文案」。
class _ScanningPlaceholder extends StatefulWidget {
  const _ScanningPlaceholder();

  @override
  State<_ScanningPlaceholder> createState() => _ScanningPlaceholderState();
}

class _ScanningPlaceholderState extends State<_ScanningPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    // 窗口隐藏（托盘/最小化）时停转，恢复后续转（2026-11-12）。
    PlatformAdapters.instance.window.visibleListenable
        .addListener(_onVisibilityChanged);
    _onVisibilityChanged();
  }

  void _onVisibilityChanged() {
    if (!PlatformAdapters.instance.window.isVisible) {
      if (_ctrl.isAnimating) _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    PlatformAdapters.instance.window.visibleListenable
        .removeListener(_onVisibilityChanged);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Container(
      height: 180,
      alignment: Alignment.center,
      child: FadeTransition(
        opacity: Tween<double>(begin: 0.35, end: 0.85).animate(_ctrl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.manage_search_rounded, size: 32, color: p.accent),
            const SizedBox(height: AuraSpace.sm),
            Text(
              l10nOf(context).plugScanning,
              style: captionOf(p, color: p.textDim),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单个插件列表项
class _PluginListItem extends StatelessWidget {
  final PluginMetadata plugin;
  final int slot;
  final bool isLoadedInThisSlot;
  final int? loadedInOtherSlot;

  /// 诚实状态：'active' 生效 / 'bypassed' 旁路 / null 未挂载。
  final String? mountState;
  final VoidCallback onLoad;
  final VoidCallback onUnload;
  /// C3：该槽挂载/卸载任务进行中（异步）。两个操作按钮据此禁用。
  final bool busy;

  /// 包裹内的子项（P2，2026-12-07）：左侧加缩进，与顶层条目区分。
  final bool nested;

  const _PluginListItem({
    required this.plugin,
    required this.slot,
    required this.isLoadedInThisSlot,
    required this.loadedInOtherSlot,
    this.mountState,
    required this.onLoad,
    required this.onUnload,
    this.busy = false,
    this.nested = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final isVst3 = plugin.format == PluginFormat.vst3;
    // D2：扫描期判定不兼容（当前唯一情形：32 位插件）——整项灰显 +
    // 名称后跟警示角标；点击"载入"由 PluginManager.loadPlugin 拦截并
    // 弹出精确原因（errorMessage），不会走到引擎。
    // 平台支持判定：Windows 平台支持 32/64 位插件，其它平台暂仅支持 64 位插件。
    final isUnsupported = !plugin.isSupported;
    final badgeColor = isVst3 ? const Color(0xFF0072FF) : const Color(0xFFE94057);
    // C3：该槽挂载/卸载进行中——两个操作按钮都要禁用，避免重复下发
    // （引擎侧也会拒绝，但提前禁用让 UI 不闪一下再失败）。
    final isBusy = busy;

    return Opacity(
      opacity: isUnsupported ? 0.55 : 1.0,
      child: Container(
      padding: EdgeInsets.only(
        left: nested ? 26 : 12,
        right: 12,
        top: 10,
        bottom: 10,
      ),
      decoration: BoxDecoration(
        color: isLoadedInThisSlot
            ? p.accent.withValues(alpha: 0.08)
            : p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(
          color: isLoadedInThisSlot ? p.accent : p.hairline,
          width: isLoadedInThisSlot ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        children: [
          // 格式小胶囊
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
            ),
            child: Text(
              plugin.format.label,
              style: TextStyle(
                color: badgeColor,
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: AuraSpace.md),

          // 名称与元数据
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      plugin.name,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: isLoadedInThisSlot
                            ? FontWeight.bold
                            : FontWeight.w500,
                        color: isLoadedInThisSlot ? p.accent : p.text,
                      ),
                    ),
                    if (isUnsupported) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: plugin.errorMessage.isNotEmpty
                            ? plugin.errorMessage
                            : l10nOf(context).plugIncompatibleHint,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: p.error.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.block_rounded,
                                  size: 10, color: p.error),
                              const SizedBox(width: 3),
                              Text(
                                l10nOf(context).plugIncompatibleBadge,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: p.error,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ] else if (!plugin.is64Bit) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: l10nOf(context).plug32BitHint,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: p.accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: p.accent.withValues(alpha: 0.35),
                              width: 1.0,
                            ),
                          ),
                          child: Text(
                            l10nOf(context).plug32BitBadge,
                            style: TextStyle(
                              fontSize: 10,
                              color: p.accent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                    // 诚实状态一个标（2026-10-22 用户定案）：
                    // 「插槽x活跃中」/「插槽x旁路」，不再并列「生效」字样。
                    if (isLoadedInThisSlot || loadedInOtherSlot != null) ...[
                      const SizedBox(width: 8),
                      Builder(builder: (ctx) {
                        final shownSlot =
                            isLoadedInThisSlot ? slot : loadedInOtherSlot!;
                        final bypassed = mountState == 'bypassed';
                        final color = bypassed
                            ? const Color(0xFFE6A23C)
                            : const Color(0xFF67C23A);
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            bypassed
                                ? l10nOf(context)
                                    .plugSlotBypassed(shownSlot + 1)
                                : l10nOf(context)
                                    .plugSlotActive(shownSlot + 1),
                            style: TextStyle(
                              fontSize: 10,
                              color: color,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        );
                      }),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${plugin.vendor.isNotEmpty ? plugin.vendor : l10nOf(context).plugThirdParty} • ${plugin.path}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: captionOf(p, color: p.textDim),
                ),
              ],
            ),
          ),

          // 操作按钮
          if (isLoadedInThisSlot)
            ElevatedButton.icon(
              onPressed: isBusy ? null : onUnload,
              icon: isBusy
                  ? const SizedBox(
                      width: 14, height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.eject_rounded, size: 14),
              label: Text(l10nOf(context).plugUnloadFromSlot),
              style: ElevatedButton.styleFrom(
                backgroundColor: p.error.withValues(alpha: 0.15),
                foregroundColor: p.error,
                elevation: 0,
                visualDensity: VisualDensity.compact,
              ),
            )
          else
            ElevatedButton.icon(
              onPressed: isBusy ? null : onLoad,
              icon: const Icon(Icons.arrow_upward_rounded, size: 14),
              label: Text(l10nOf(context).plugLoadToSlot(slot + 1)),
              style: ElevatedButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: p.accentContrast,
                visualDensity: VisualDensity.compact,
              ),
            ),
        ],
      ),
      ),
    );
  }
}

/// 特性徽章
