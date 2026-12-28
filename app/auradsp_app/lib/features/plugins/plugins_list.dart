// part of plugins_page.dart —— P1 按区拆分，纯搬运零改行。
part of '../plugins_page.dart';

/// 分类药丸横向滚动容器：保留鼠标拖拽，同时把纵向/横向滚轮映射为
/// 横向滚动，并经 pointerSignalResolver 独占信号避免带动整页。
class _HorizontalPillsScroll extends StatefulWidget {
  final Widget child;

  const _HorizontalPillsScroll({required this.child});

  @override
  State<_HorizontalPillsScroll> createState() => _HorizontalPillsScrollState();
}

class _HorizontalPillsScrollState extends State<_HorizontalPillsScroll> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (position.maxScrollExtent <= position.minScrollExtent) return;
    final delta =
        event.scrollDelta.dy != 0 ? event.scrollDelta.dy : event.scrollDelta.dx;
    if (delta == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!_controller.hasClients) return;
      final p = _controller.position;
      final target =
          (p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent);
      _controller.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      child: Listener(
        onPointerSignal: _onPointerSignal,
        // UX-SET-24：右缘渐隐暗示药丸可横滑。
        child: ShaderMask(
          shaderCallback: (rect) => const LinearGradient(
            colors: [Colors.white, Colors.white, Colors.transparent],
            stops: [0.0, 0.92, 1.0],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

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
    Widget pill(String id, String label, int count, {bool comingSoon = false}) {
      final body = _FilterPill(
        // 录制 id 即 key（S2）：all / vst3 / clap / … 是格式代号，不随本地化变。
        key: ValueKey('plug.filter.$id'),
        label: label,
        count: count,
        selected: selected == id,
        onTap: () => onSelect(id),
      );
      if (!comingSoon) return body;
      // 预留格式（AU/LV2）：按钮可见、灰显、不可点——扫描/挂载驱动
      // 尚未实现，悬停给出明确说明。（VST2 已于 2026-11-03 解禁。）
      // UX-SET-24：灰药丸点按弹说明（触屏无悬停 Tooltip）。
      return Tooltip(
        message: l10nOf(context).plugFormatSoon,
        child: Opacity(
          opacity: 0.45,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              final l = l10nOf(context);
              showAuraChoiceDialog<bool>(
                context: context,
                title: label,
                message: l.plugFormatSoon,
                blocking: false,
                actions: [
                  AuraChoiceAction(label: l.setUxOk, value: true, primary: true),
                ],
              );
            },
            child: IgnorePointer(child: body),
          ),
        ),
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

/// 单个筛选药丸。独立成类是为了录制：点击时要用**药丸自身**的 context 取
/// 矩形（S2），闭包里拿不到；与插槽 tab（_SlotTab）同式。
class _FilterPill extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // 构建期登记（与下面的命中同 id、同 kind）：没点过的筛选项也进分母。
    registerBaseControl(baseControlTraceId(key), widget: 'pill');
    return GestureDetector(
      onTap: () {
        baseControlHit(
          baseControlTraceId(key),
          context: context,
          widget: 'pill',
          section: 'plugins',
          label: label,
        );
        onTap();
      },
      // UX-SET-12：药丸命中高触屏抬到 44，视觉居中不变。
      child: SizedBox(
        height: context.touchTargetAtLeast(28),
        child: Center(
          widthFactor: 1,
          child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.accent.withValues(alpha: 0.15) : p.panelRaised,
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          border: Border.all(color: selected ? p.accent : p.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: selected ? p.accent : p.text,
              ),
            ),
            const SizedBox(width: 4),
            Container(
              height: 16,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: selected ? p.accent : p.hairline,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 10,
                  height: 1.0,
                  fontWeight: FontWeight.bold,
                  color: selected ? p.accentContrast : p.textDim,
                ),
              ),
            ),
          ],
        ),
          ),
        ),
      ),
    );
  }
}

/// 列表条目与槽内实际插件是否同源。
///
/// 同一路径的一包多插件必须比较 id；但快扫/旧缓存条目只有文件级 path、
/// id 为空，而加载后的槽状态带真实 id。此时空 id 按“未知具体条目”的通配
/// 处理，否则一次普通重扫就会让已挂载项显示成未挂载、卸载入口消失。
bool sameMountedPlugin(PluginMetadata listed, PluginMetadata? mounted) {
  if (mounted == null || mounted.path != listed.path) return false;
  return listed.id.isEmpty || mounted.id.isEmpty || mounted.id == listed.id;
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
            Text(l10nOf(context).plugNoPluginsHint, style: captionOf(p)),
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

    // 打平为「厂商头 + 包裹段 + 插件行」序列，保持 ListView 懒构建。
    // 一包多插件（P2，2026-12-07）：同一 path 且 id 互不相同的多条聚成一个
    // 包裹，**嵌在所属厂商组内**——厂商分组是顶层语义，包裹是组内语义，
    // 两者视觉与操作都不同（包裹头没有挂载按钮）。
    //
    // 2026-12-07 二次改版（业主反馈「有包裹但很难看、对齐有问题、没有包裹感」）：
    // 包裹改为**一个整体容器**（头行与子项同属一个圆角盒子），不再把
    // 头行与每个子项当作独立卡片——旧样式既没有容器感，相邻圆角边框
    // 还会叠成双线（业主截图里的「粘连」）。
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
        rows.add(
          _PluginRow.bundle(
            key,
            _bundleDisplayName(list),
            list.length,
            plugins: list,
            collapsed: _collapsedBundles.contains(key),
          ),
        );
      }
    });

    return Container(
      // UX-SET-22：窄屏随页展开，不被内层列表黏住。
      constraints: BoxConstraints(
        maxHeight: context.isCompactWidth ? double.infinity : 460,
      ),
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
                  // 录制 id 即 key（S2）。厂商名为空的所有条目同属一个
                  // 「未知厂商」组，所以空名也不会在页面上撞 key。
                  key: ValueKey('plug.vendor.${row.vendor}'),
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
                final collapsed = _collapsedBundles.contains(row.bundleKey);
                return _BundleBlock(
                  // 包裹的身份是插件文件路径：页面上可以有多个包裹，
                  // 录制 id 必须逐个区分（原先全部共用一个 const key）。
                  bundlePath: row.bundleKey,
                  name: row.bundleName,
                  count: row.bundleCount,
                  collapsed: collapsed,
                  plugins: row.bundlePlugins,
                  onToggle: () => setState(() {
                    if (!_collapsedBundles.remove(row.bundleKey)) {
                      _collapsedBundles.add(row.bundleKey);
                    }
                  }),
                  itemBuilder: (plugin, isLast) =>
                      _buildItem(plugin, nested: true, showDivider: !isLast),
                );
              }
              return _buildItem(row.plugin!);
            },
          ),
        ),
      ),
    );
  }

  /// 单条插件行。挂载状态按 `path + id` 判定（B1）：同包条目共享 path，
  /// 只有 id 不同——只比 path 会让挂一个整包全亮。
  Widget _buildItem(
    PluginMetadata plugin, {
    bool nested = false,
    bool showDivider = false,
  }) {
    final manager = widget.manager;
    final slot = widget.slot;
    final onLoad = widget.onLoad;
    final onUnload = widget.onUnload;

    final isLoadedInThisSlot =
        manager.isSlotActive(slot) &&
        sameMountedPlugin(plugin, manager.getSlotPlugin(slot));

    int? loadedInOtherSlot;
    for (var s = 0; s < PluginManager.kMaxSlots; s++) {
      if (s != slot &&
          manager.isSlotActive(s) &&
          sameMountedPlugin(plugin, manager.getSlotPlugin(s))) {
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
      nested: nested,
      inBundle: nested,
      showDivider: showDivider,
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

  /// 包裹内的全部子插件（按扫描顺序）。整包渲染成一个容器，
  /// 因此这里带的是完整列表而不是逐行标记。
  final List<PluginMetadata> bundlePlugins;

  const _PluginRow._({
    this.header = false,
    this.bundleHeader = false,
    this.vendor = '',
    this.vendorCount = 0,
    this.plugin,
    this.bundleKey = '',
    this.bundleName = '',
    this.bundleCount = 0,
    this.bundlePlugins = const [],
  });

  factory _PluginRow.header(String vendor, int count) =>
      _PluginRow._(header: true, vendor: vendor, vendorCount: count);

  factory _PluginRow.bundle(
    String key,
    String name,
    int count, {
    required List<PluginMetadata> plugins,
    required bool collapsed,
  }) => _PluginRow._(
    bundleHeader: true,
    bundleKey: key,
    bundleName: name,
    bundleCount: count,
    bundlePlugins: plugins,
  );

  factory _PluginRow.item(PluginMetadata p) =>
      _PluginRow._(header: false, plugin: p);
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

/// 包裹容器的一段（2026-12-07 二次改版）。
///
/// 为什么是「一个容器」而不是「头行 + N 个独立卡片」：
/// 旧实现把包裹头和每个子项都画成独立圆角卡片，一包 198 个插件就是
/// 198 张紧贴的卡片——既没有包裹感，相邻圆角边框还会叠成双线（业主
/// 截图里的「粘连」）。
///
/// 现在整包是一个圆角盒子：外框只画一圈，头行是盖、子项之间只用分隔线。
/// 子项行不再自带圆角与边框，因此不会再有双线。
///
/// 对齐：头行的图标列与子项的格式徽章列同为 46px，名称从同一个 x 起排；
/// 两端的 padding 也一致，所以「含 N 个」与挂载按钮落在同一条右边线上。
class _BundleBlock extends StatelessWidget {
  /// 包裹的插件文件路径（同包多条目共享），只用来派生包裹头的录制 id。
  final String bundlePath;
  final String name;
  final int count;
  final bool collapsed;
  final VoidCallback onToggle;

  /// 包裹内的全部子插件（按扫描顺序）。
  final List<PluginMetadata> plugins;

  /// 子项渲染回调：`isLast` 为真时不画分隔线（否则与容器底边叠成双线）。
  final Widget Function(PluginMetadata plugin, bool isLast) itemBuilder;

  const _BundleBlock({
    required this.bundlePath,
    required this.name,
    required this.count,
    required this.collapsed,
    required this.onToggle,
    required this.plugins,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Padding(
      // 与厂商分组头形成层级：分组是顶层标题，包裹缩进一级成为组内容器。
      padding: const EdgeInsets.only(left: 16, right: 2, top: 3, bottom: 3),
      child: Container(
        // 圆角裁切：头行实色底与子项高亮都不会溢出圆角。
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          // 容器底比页面卡片更暗，形成「内嵌分组」的凹槽感；再用 panel
          // 实色做头行当盖子。若容器也用 panelRaised，与外层卡片几乎同色，
          // 看上去就只剩几条线——这正是上一版「没有包裹感」的原因。
          color: p.bg.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(AuraRadius.md),
          // 必须是 uniform 边框：Flutter 不允许「不同颜色的边 + 圆角」
          // （Border.paint 会直接 assert）。左侧色带改用头行内的小竖条。
          border: Border.all(color: p.hairline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ValueKey 供生成式 UI 测试定位（见 docs/20-执行/UI交互录制
            // 与坐标化UI测试体系-设计-2026-12-07.md §6.4）。文案会变，
            // 这个 key 不变。带路径后缀：每个包裹一枚，页面上有多个包裹时
            // 仍能被 find.byKey 唯一定位（原先 const 同名 key 会全撞）。
            _BundleHeader(
              key: ValueKey('plug.bundle.header#$bundlePath'),
              name: name,
              count: count,
              collapsed: collapsed,
              onTap: onToggle,
            ),
            if (!collapsed)
              for (var i = 0; i < plugins.length; i++)
                itemBuilder(plugins[i], i == plugins.length - 1),
          ],
        ),
      ),
    );
  }
}

/// 包裹头（一包多插件，P2 2026-12-07）。
///
/// 与厂商分组头的区别（业主 2026-12-07 要求"形式、设计和含义区别于厂商分组"）：
///   - 嵌在厂商组内、与子项同处一个容器，不是顶层分组；
///   - 名称是插件自报名或文件名，不是厂商；
///   - **右侧没有挂载按钮**——挂载是子项的粒度，头行只负责折叠与展示条数；
///   - 图标列与子项的格式徽章同宽，名称列严格对齐。
class _BundleHeader extends StatelessWidget {
  final String name;
  final int count;
  final bool collapsed;
  final VoidCallback onTap;

  /// 与子项格式徽章列同宽：头行的包裹图标落在徽章列左侧，名称从同一
  /// x 起排。宽度写死而不是用 IntrinsicWidth，是因为 CLAP/VST3/VST2
  /// 徽章宽度不同，跟着内容走会让每个包裹的名称起点都不一样。
  static const double _badgeColumnWidth = 46;

  const _BundleHeader({
    super.key,
    required this.name,
    required this.count,
    required this.collapsed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    // 构建期登记（与下面的命中同 id、同 kind）：没点过的包裹头也进分母。
    registerBaseControl(baseControlTraceId(key), widget: 'bundleHeader');
    return InkWell(
      // 折叠 / 展开包裹。几何自报（S2）：InkWell 是本控件的根，build 的
      // context 即它的 box，与 find.byKey 定位到的是同一个。
      onTap: () {
        baseControlHit(
          baseControlTraceId(key),
          context: context,
          widget: 'bundleHeader',
          section: 'plugins',
          label: name,
          value: collapsed,
        );
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          // 盖子比子项实：容器底是压暗的凹槽，头行用 panel 实色浮起来。
          color: p.panel,
          border: collapsed
              ? null
              : Border(bottom: BorderSide(color: p.hairline)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: _badgeColumnWidth,
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 12,
                    decoration: BoxDecoration(
                      color: p.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.inventory_2_outlined, size: 14, color: p.accent),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.text,
                  letterSpacing: 0.1,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              l.plugBundleContains(count),
              style: captionOf(p, color: p.textDim),
            ),
            const SizedBox(width: 6),
            Icon(
              collapsed
                  ? Icons.chevron_right_rounded
                  : Icons.expand_more_rounded,
              size: 17,
              color: p.textDim,
            ),
          ],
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
    super.key,
    required this.vendor,
    required this.count,
    required this.collapsed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final label = vendor.isEmpty ? l10nOf(context).plugUnknownVendor : vendor;
    // 构建期登记（与下面的命中同 id、同 kind）：没点过的厂商组头也进分母。
    registerBaseControl(baseControlTraceId(key), widget: 'vendorHeader');
    return InkWell(
      onTap: () {
        // 折叠 / 展开厂商组。几何自报（S2），口径同 _BundleHeader。
        baseControlHit(
          baseControlTraceId(key),
          context: context,
          widget: 'vendorHeader',
          section: 'plugins',
          label: label,
          value: collapsed,
        );
        onTap();
      },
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
    PlatformAdapters.instance.window.visibleListenable.addListener(
      _onVisibilityChanged,
    );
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
    PlatformAdapters.instance.window.visibleListenable.removeListener(
      _onVisibilityChanged,
    );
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

/// 列表条目的稳定标识（录制 id / ValueKey 用）。优先插件 id；快扫与旧缓存
/// 条目只有文件级 path、id 为空，此时退回 path——否则所有无 id 条目都会
/// 撞成同一个 key，`find.byKey` 无法唯一定位。
String _pluginItemId(PluginMetadata plugin) =>
    plugin.id.isNotEmpty ? plugin.id : plugin.path;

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

  /// 是否是包裹容器的子项（2026-12-07 二次改版）。
  /// 为真时不再画独立圆角卡片——外层容器已经画了边框，子项只画分隔线，
  /// 否则会变回「一叠卡片」。
  final bool inBundle;

  /// 是否画底部分隔线（包裹内除末行外都要画）。
  final bool showDivider;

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
    this.inBundle = false,
    this.showDivider = false,
  });

  /// 不兼容角标（2026-12-07）：三类原因给三种文案。
  ///
  /// 旧实现只有一句「32 位不兼容」，连"在 Windows 上扫到 Linux 的 .clap"
  /// 也这么写——用户会去装 64 位包，而问题根本不在位数。现在按
  /// [PluginCompatIssue] 分派：外来平台用警告色并点名平台，32 位沿用
  /// 既有文案，格式损坏单独说「无法加载」。
  Widget _pluginCompatBadge(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final target = _platformLabel(plugin.binaryPlatform);
    switch (plugin.compatIssue) {
      case PluginCompatIssue.foreignPlatform:
        return _CompatBadge(
          color: p.warning,
          icon: Icons.devices_other_rounded,
          label: l.plugPlatformIncompatibleBadge(target),
          tooltip: l.plugPlatformIncompatibleHint(
            target,
            _platformLabel(PlatformProfile.os),
          ),
        );
      case PluginCompatIssue.bit32:
        return _CompatBadge(
          color: p.error,
          icon: Icons.block_rounded,
          label: l.plugIncompatibleBadge,
          tooltip: l.plugIncompatibleHint,
        );
      case PluginCompatIssue.archUnsupported:
        final arch = _archLabel(plugin.binaryArch);
        return _CompatBadge(
          color: p.error,
          icon: Icons.memory_rounded,
          label: l.plugArchIncompatibleBadge(arch),
          tooltip: plugin.errorMessage.isNotEmpty
              ? plugin.errorMessage
              : l.plugArchIncompatibleHint(arch),
        );
      case PluginCompatIssue.unreadable:
        return _CompatBadge(
          color: p.error,
          icon: Icons.report_gmailerrorred_rounded,
          label: l.plugUnreadableBadge,
          tooltip: plugin.errorMessage.isNotEmpty
              ? plugin.errorMessage
              : l.plugUnreadableHint,
        );
      case PluginCompatIssue.none:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final isVst3 = plugin.format == PluginFormat.vst3;
    // D2：扫描期判定不兼容——整项灰显 + 名称后跟警示角标；点击"载入"
    // 由 PluginManager.loadPlugin 拦截并弹出精确原因，不会走到引擎。
    // 2026-12-07：不兼容原因分三类（外来平台 / 32 位 / 文件损坏），
    // 角标与 tooltip 各自给准确文案，不再一律写「32 位不兼容」。
    final isUnsupported = !plugin.isSupported;
    // UX-SET-19：格式徽章色收敛到 palette 语义色。
    final badgeColor = isVst3 ? p.accent : p.error;
    // C3：该槽挂载/卸载进行中——两个操作按钮都要禁用，避免重复下发
    // （引擎侧也会拒绝，但提前禁用让 UI 不闪一下再失败）。
    final isBusy = busy;

    // 录制 id（S2）：这一行的载入 / 卸载按钮互斥出现，共用一个 id。按钮
    // 回调不带 context，取不到按钮自身的矩形，由调用处的 Builder 内层补。
    final itemId = 'plug.item.${_pluginItemId(plugin)}';
    // 构建期登记：没点过载入/卸载的条目也进覆盖率的分母。
    DebugTrace.instance.registerControl(itemId, kind: 'button');
    void press(BuildContext btnCtx, VoidCallback action) {
      baseControlHit(
        itemId,
        context: btnCtx,
        widget: 'button',
        section: 'plugins',
        label: plugin.name,
        value: isLoadedInThisSlot ? 'unload' : 'load',
      );
      action();
    }

    final content = Row(
      children: [
        // 格式小胶囊：包裹内固定列宽（46），让整包 N 行的名称起点严格
        // 一致；包外恢复按内容自适应，保持原有单条卡片观感。
        SizedBox(
          width: inBundle ? 46 : null,
          child: Align(
            alignment: inBundle ? Alignment.centerLeft : Alignment.center,
            child: Container(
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
          ),
        ),
        SizedBox(width: inBundle ? 10 : AuraSpace.md),

        // 名称与元数据
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                    plugin.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: isLoadedInThisSlot ? p.accent : p.text,
                    ),
                    ),
                  ),
                  if (plugin.compatIssue != PluginCompatIssue.none) ...[
                    const SizedBox(width: 8),
                    _pluginCompatBadge(context),
                  ] else if (!plugin.is64Bit) ...[
                    const SizedBox(width: 8),
                    Tooltip(
                      message: l10nOf(context).plug32BitHint,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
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
                    Builder(
                      builder: (ctx) {
                        final shownSlot = isLoadedInThisSlot
                            ? slot
                            : loadedInOtherSlot!;
                        final bypassed = mountState == 'bypassed';
                        final color = bypassed ? p.warning : p.success;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            bypassed
                                ? l10nOf(context)
                                      .plugSlotBypassed(shownSlot + 1)
                                : l10nOf(context).plugSlotActive(shownSlot + 1),
                            style: TextStyle(
                              fontSize: 10,
                              color: color,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                // 包裹内不重复整包路径：同包 N 行的 path 完全相同，逐行
                // 打印 N 次既是噪音也不利于扫读（业主截图里的主要杂乱
                // 来源）。包外保持 vendor • path 原样。
                inBundle
                    ? (plugin.vendor.isNotEmpty
                          ? plugin.vendor
                          : l.plugThirdParty)
                    : '${plugin.vendor.isNotEmpty ? plugin.vendor : l.plugThirdParty} • ${middleEllipsisPath(plugin.path)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: captionOf(p, color: p.textDim),
              ),
            ],
          ),
        ),

        // 操作按钮。
        // 包裹内用紧凑图标按钮：一包 198 个插件时，198 个「载入至插槽 1」
        // 文字按钮是页面最吵的元素（业主截图的观感主要来源）。图标按钮
        // 宽度固定，右端严格对齐，仍是同一个动作、同一个 tooltip 文案。
        if (inBundle)
          Tooltip(
            message: isLoadedInThisSlot
                ? l.plugUnloadFromSlot
                : l.plugLoadToSlot(slot + 1),
            child: _CompactActionButton(
              // 每个条目一个唯一 key，供 UI 测试与录制回放定位那一行（S2）。
              key: ValueKey(itemId),
              traceLabel: plugin.name,
              traceValue: isLoadedInThisSlot ? 'unload' : 'load',
              icon: isLoadedInThisSlot
                  ? Icons.eject_rounded
                  : Icons.arrow_upward_rounded,
              color: isLoadedInThisSlot ? p.error : p.accent,
              busy: isBusy,
              onTap: isBusy ? null : (isLoadedInThisSlot ? onUnload : onLoad),
            ),
          )
        else if (isLoadedInThisSlot)
          Builder(
            builder: (btnCtx) => ElevatedButton.icon(
            key: ValueKey(itemId),
            onPressed: isBusy ? null : () => press(btnCtx, onUnload),
            icon: isBusy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.eject_rounded, size: 14),
            label: Text(l.plugUnloadFromSlot),
            style: ElevatedButton.styleFrom(
              backgroundColor: p.error.withValues(alpha: 0.15),
              foregroundColor: p.error,
              elevation: 0,
              visualDensity: VisualDensity.compact,
            ),
          ),
          )
        else
          Builder(
            builder: (btnCtx) => ElevatedButton.icon(
            key: ValueKey(itemId),
            onPressed: isBusy ? null : () => press(btnCtx, onLoad),
            icon: const Icon(Icons.arrow_upward_rounded, size: 14),
            label: Text(l.plugLoadToSlot(slot + 1)),
            style: ElevatedButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.accentContrast,
              visualDensity: VisualDensity.compact,
            ),
          ),
          ),
      ],
    );

    // 包裹内不画独立卡片：外层容器的边框与左侧色带已经界定范围，
    // 子项只负责分隔线与挂载态高亮，否则会退回「一叠卡片」。
    if (inBundle) {
      return Opacity(
        opacity: isUnsupported ? 0.6 : 1.0,
        child: Container(
          decoration: BoxDecoration(
            color: isLoadedInThisSlot ? p.accent.withValues(alpha: 0.08) : null,
            border: showDivider
                ? Border(bottom: BorderSide(color: p.hairline))
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            child: content,
          ),
        ),
      );
    }

    return Opacity(
      opacity: isUnsupported ? 0.55 : 1.0,
      child: Container(
        padding: EdgeInsets.fromLTRB(nested ? 26 : 12, 10, 12, 10),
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
        child: content,
      ),
    );
  }
}

/// 平台标签：把引擎的规范标识转成用户可读名。
/// 只做展示，不参与判定——判定一律用 [PluginMetadata.binaryPlatform]。
String _platformLabel(String tag) {
  switch (tag) {
    case 'windows':
      return 'Windows';
    case 'linux':
      return 'Linux';
    case 'macos':
      return 'macOS';
    case 'android':
      return 'Android';
    default:
      return tag.isEmpty ? 'Unknown' : tag;
  }
}

/// 架构标签：把引擎的规范标识转成用户可读名（PLG-57）。
/// 只做展示，不参与判定——判定一律用 [PluginMetadata.binaryArch]。
String _archLabel(String tag) {
  switch (tag) {
    case 'x86':
      return 'x86';
    case 'x64':
      return 'x64';
    case 'arm64':
      return 'ARM64';
    default:
      return tag.isEmpty ? 'Unknown' : tag;
  }
}

/// 包裹内的紧凑操作按钮（2026-12-07）。
///
/// 为什么不是文字按钮：一包可能有上百个插件，每个都摆一颗「载入至插槽 1」
/// 会把列表压成一片按钮墙。图标按钮宽度固定（34），右端仍与头行严格对齐，
/// 语义靠 tooltip 补足。
class _CompactActionButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final bool busy;
  final VoidCallback? onTap;

  /// 录制用（S2）：写进 control.hit 的 label / value；key 即录制 id。
  final String? traceLabel;
  final String? traceValue;

  const _CompactActionButton({
    super.key,
    required this.icon,
    required this.color,
    required this.busy,
    required this.onTap,
    this.traceLabel,
    this.traceValue,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    if (enabled) registerBaseControl(baseControlTraceId(key), widget: 'button');
    // UX-SET-12：载入钮命中触屏抬到 44。
    return SizedBox(
      width: context.touchTargetAtLeast(34),
      height: context.touchTargetAtLeast(28),
      child: Material(
        color: color.withValues(alpha: enabled ? 0.16 : 0.07),
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: onTap == null
              // 几何自报：build 的 context 即根 SizedBox（34×28 命中区），
              // 与 find.byKey 定位到的是同一个 box。
              ? null
              : () {
                  baseControlHit(
                    baseControlTraceId(key),
                    context: context,
                    widget: 'button',
                    section: 'plugins',
                    label: traceLabel,
                    value: traceValue,
                  );
                  onTap!();
                },
          borderRadius: BorderRadius.circular(6),
          child: Center(
            child: busy
                ? SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: color,
                    ),
                  )
                : Icon(icon, size: 15, color: color),
          ),
        ),
      ),
    );
  }
}

/// 不兼容角标（小胶囊 + 图标 + tooltip）。
///
/// 抽出来的原因：三类原因（外来平台 / 32 位 / 格式损坏）的容器样式完全
/// 相同，只有颜色、图标与文案不同。复制三份会让后续改样式必然漏一处。
class _CompatBadge extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final String tooltip;

  const _CompatBadge({
    required this.color,
    required this.icon,
    required this.label,
    required this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 10, color: color),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 特性徽章
