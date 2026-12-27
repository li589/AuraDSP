/*
 * resource_library_shell.dart — 通用「资源库」对话框基类（EEL2 / DDC / 卷积共用）。
 *
 * 业主口径（2026-12-15 晚）：
 *   「这两个太难看了，可以复用/参照 EEL 脚本的脚本库设计（或者做一个通用基类，
 *    三个从该基类中继承）。同时顺便改一下 EEL 脚本库的 UI：标题就叫『EEL2 脚本库』，
 *    下面显示『脚本目录』文字，这个基类可以设计为可选显示，EEL2 不显示『脚本目录』，
 *    VDC、卷积脉冲显示『目录』；基类支持添加当前脚本功能，但对 VDC/卷积不启用；
 *    EEL2 下面两个按钮『添加外部目录』和『关闭』以及上面的『保存当前脚本到库』
 *    全部变成最底下一行：『保存当前』『导入目录』『关闭』；VDC 与卷积脉冲没有
 *    上面独占一行的『脚本名称输入框』和下面『保存当前』两个控件。
 *    另外安装的 App 应该有指定默认/系统初始的文件夹，有的文件夹不能移除，
 *    注意打开任何文件/文件夹均通过统一的底层文件（夹）导入/选择的安全检查模块。」
 *
 * 视觉结构（自上而下）：
 *   标题行（图标 + 标题 + 关闭叉）
 *   [可选] 小节标题（EEL2 隐藏「脚本目录」，DDC/卷积显示「目录」）
 *   目录列表盒：系统初始（锁定）/ 安装内置（锁定）/ 用户（可移除）
 *   [可选] 条目小节标题（EEL2 显示「脚本列表」）
 *   搜索框
 *   条目列表盒
 *   [可选] 保存名输入框（仅 EEL2）
 *   底部分隔线 + 单行按钮：[保存当前] [导入目录] …… [关闭]
 *
 * 数据驱动方式：目录与条目由 `dirsProvider` / `entriesProvider` 惰性取数，
 * 增删目录后基类自动重新取数并重建，子类无需持有可变副本。
 *
 * 安全：目录存在性统一走 ResourceGate.directoryExists；目录添加/文件选择
 * 一律经 ResourceGate + AuraPathPickerDialog，不在本层直接 open/read。
 */
import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/error_sink.dart';
import '../l10n/gen/app_localizations.dart';
import '../core/io/resource_gate.dart';
import '../core/selection/resource_library.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import 'aura_dialog.dart';
import 'chrome.dart';

/// 一条目录（系统初始 / 安装内置 / 用户）。locked 的条目不可移除。
class ResourceDirEntry {
  const ResourceDirEntry({required this.path, required this.kind});

  final String path;

  /// 'system'（App 指定默认，锁定）| 'install'（安装内置，锁定）| 'user'（可移除）
  final String kind;

  bool get locked => kind != 'user';
}

/// 基类通用条目模型。
class ResourceLibraryItem {
  const ResourceLibraryItem({
    required this.name,
    required this.path,
    this.subtitle = '',
    this.locked = false,
    this.group = ResourceLibraryItem.commonGroup,
  });

  /// 「未分组」的展示名。直接放在导入目录根下的文件归入此组。
  static const String commonGroup = 'Common';

  final String name;
  final String path;

  /// 副标题（如大小 / 来源）。
  final String subtitle;

  /// 只读条目（安装内置来源常为只读）。
  final bool locked;

  /// 所属分组：一级子目录名；根目录下的文件为 [commonGroup]。
  final String group;

  /// 是否为「未分组」（根目录直放），用于列表里区别真正的同名子目录。
  bool get isCommonGroup => group == commonGroup;
}

/// 通用资源库对话框基类。子类实现数据提供者与四个回调即可。
abstract class ResourceLibraryShell extends StatefulWidget {
  const ResourceLibraryShell({
    super.key,
    required this.l,
    required this.title,
    required this.dirsProvider,
    required this.entriesProvider,
    this.showDirSectionTitle = false,
    this.dirSectionTitle = '',
    this.showEntriesSectionTitle = false,
    this.entriesSectionTitle = '',
    this.enableSaveCurrent = false,
    this.saveButtonLabel = '',
    this.showImportFile = false,
    this.importFileLabel = '',
    this.importDirLabel = '',
    this.currentItemPath,
    this.closeLabel = '',
    this.emptyHint = '',
    this.maxWidth = 760,
    this.maxHeight = 560,
    this.filterEntriesByDir = false,
    this.initialSelectedDir,
    this.checkingDirs = false,
  });

  /// 本地化实例（文案一律经此取，禁止硬编码文字）。
  final AppLocalizations l;

  /// 标题（「EEL2 脚本库」「VDC 滤波器」「脉冲响应 (IR)」）。
  final String title;

  /// 目录取数：每次重载都会重新调用（保证增删后立刻生效）。
  final List<ResourceDirEntry> Function() dirsProvider;

  /// 条目取数（异步：EEL2 脚本要从磁盘读）。`selectedDir` 仅在
  /// filterEntriesByDir 时有意义。返回 (条目, 跳过数)。
  final Future<({List<ResourceLibraryItem> items, int skipped})> Function(
    String? selectedDir,
  )
  entriesProvider;

  /// 是否显示「目录 / 脚本目录」小节标题。EEL2 为 false。
  final bool showDirSectionTitle;
  final String dirSectionTitle;

  /// 是否显示条目小节标题（EEL2 显示「脚本列表」）。
  final bool showEntriesSectionTitle;
  final String entriesSectionTitle;

  /// 是否启用「保存当前」功能（仅 EEL2）。
  final bool enableSaveCurrent;
  final String saveButtonLabel;

  /// 是否显示「导入文件」（DDC/卷积需要；EEL 已有自己的导入流程）。
  final bool showImportFile;
  final String importFileLabel;

  final String importDirLabel;

  /// 当前已加载文件路径，仅用于列表勾选/高亮，不改变点击即选择的语义。
  final String? currentItemPath;
  final String closeLabel;
  final String emptyHint;
  final double maxWidth;
  final double maxHeight;

  /// 是否「点目录 → 只列该目录条目」（EEL2 脚本库语义）。
  /// false 时条目跨目录聚合（DDC / 卷积语义）。
  final bool filterEntriesByDir;

  /// 初次选中的目录（filterEntriesByDir 为 true 时生效）。
  final String? initialSelectedDir;

  /// 目录存在性检测进行中（EEL2 用于顶部小 spinner）。
  final bool checkingDirs;

  // ── 子类钩子（基类在这些回调返回后自动重载取数并重建） ──

  /// 添加目录：子类在此弹 AuraPathPickerDialog 并做持久化。
  Future<void> onImportDir(BuildContext context) async {}

  /// 导入单个库外文件（Android 走 SAF 拷贝到应用缓存）。
  Future<void> onImportFile(BuildContext context) async {}

  /// 移除用户目录：子类做持久化；需要提示时自行检查 context.mounted。
  Future<void> onRemoveDir(BuildContext context, String path) async {}

  /// 点击「保存当前」（仅 enableSaveCurrent 为 true 时可用）。
  Future<void> onSaveCurrent(BuildContext context, String name) async {}

  /// 点击条目：子类决定是否 pop。返回 false 表示条目已失效，基类会重扫。
  Future<bool> onSelectItem(
    BuildContext context,
    ResourceLibraryItem item,
  ) async =>
      true;

  /// 打开目录（统一经平台 shell）。
  void onOpenDir(String path) {}

  /// 选中某目录（仅 filterEntriesByDir 为 true 时调用；子类可持久化）。
  void onSelectDir(String path) {}

  @override
  State<ResourceLibraryShell> createState() => _ResourceLibraryShellState();
}

sealed class _EntryRow {
  const _EntryRow();
}

class _GroupHeaderRow extends _EntryRow {
  const _GroupHeaderRow(this.group);

  final ({String name, bool isCommon, List<ResourceLibraryItem> items}) group;
}

class _ItemEntryRow extends _EntryRow {
  const _ItemEntryRow(
    this.item, {
    required this.inCommon,
    this.indent = AuraSpace.lg,
  });

  final ResourceLibraryItem item;
  final bool inCommon;
  final double indent;
}

class _DividerEntryRow extends _EntryRow {
  const _DividerEntryRow();
}

class _ResourceLibraryShellState extends State<ResourceLibraryShell> {
  late final TextEditingController _searchCtrl;

  /// 保存名输入框（仅 enableSaveCurrent 时创建，避免无谓分配）。
  TextEditingController? _saveNameCtrl;

  final ScrollController _dirScrollCtrl = ScrollController();
  final ScrollController _entryScrollCtrl = ScrollController();

  String _query = '';
  List<ResourceDirEntry> _dirs = const [];
  List<ResourceLibraryItem> _entries = const [];
  String? _selectedDir;
  bool _loading = false;
  bool _loadFailed = false;
  int _skipped = 0;

  /// 折叠的分组名集合（默认全部展开）。
  final Set<String> _collapsedGroups = <String>{};

  bool _dirExists(String path) => ResourceGate.directoryExists(path);

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
    if (widget.enableSaveCurrent) {
      // UX-LIB-04：保存名默认留空、hint 引导（不再预填硬编码名）。
      _saveNameCtrl = TextEditingController();
    }
    _selectedDir = widget.initialSelectedDir;
    _reload();
  }

  @override
  void dispose() {
    _dirScrollCtrl.dispose();
    _entryScrollCtrl.dispose();
    _searchCtrl.dispose();
    _saveNameCtrl?.dispose();
    super.dispose();
  }

  /// 重新取数（目录增删 / 保存后调用）。目录同步取，条目异步取。
  Future<void> _reload() async {
    if (!mounted) return;
    _dirs = widget.dirsProvider();
    if (widget.filterEntriesByDir &&
        (_selectedDir == null || !_dirs.any((d) => d.path == _selectedDir))) {
      _selectedDir = _dirs.isEmpty ? null : _dirs.first.path;
    }
    final targetDir = _selectedDir;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final res = await widget.entriesProvider(targetDir);
      if (!mounted || _selectedDir != targetDir) return;
      setState(() {
        _entries = res.items;
        _skipped = res.skipped;
        _loading = false;
      });
    } catch (e, st) {
      swallow(e, st);
      // UX-LIB-08：加载失败明示 + 可重试，不再静默空列表。
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  void _selectDir(String path) {
    if (_selectedDir == path) return;
    _selectedDir = path;
    widget.onSelectDir(path);
    _reload();
  }

  List<ResourceLibraryItem> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    // UX-LIB-07：匹配范围扩到副标题/分组/路径。
    return _entries
        .where(
          (e) =>
              e.name.toLowerCase().contains(q) ||
              e.subtitle.toLowerCase().contains(q) ||
              e.group.toLowerCase().contains(q) ||
              e.path.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  Future<void> _handleImportDir() async {
    await widget.onImportDir(context);
    if (mounted) _reload();
  }

  /// UX-LIB-13：移除目录先确认（按钮与「打开」相邻、误触成本高）。
  Future<void> _handleRemoveDir(String path) async {
    final l = widget.l;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.libShellRemoveDirConfirmTitle),
        content: Text('${l.libShellRemoveDirConfirmBody}\n$path'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.dlgCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.libRemove),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await widget.onRemoveDir(context, path);
    if (mounted) _reload();
  }

  Future<void> _handleImportFile() async {
    await widget.onImportFile(context);
    if (mounted) _reload();
  }

  /// 保存名留空时的默认文件名（L-28，2026-12-21：固定字面量——此前把
  /// l10n 占位文案当文件名，切换语言就会改默认落盘名）。
  static const String kDefaultSaveName = 'my-script';

  Future<void> _handleSave() async {
    final typed = _saveNameCtrl?.text.trim() ?? '';
    final name = typed.isEmpty ? kDefaultSaveName : typed;
    if (!mounted) return;
    await widget.onSaveCurrent(context, name);
    if (mounted) _reload();
  }

  Future<void> _handleSelectItem(ResourceLibraryItem item) async {
    final valid = await widget.onSelectItem(context, item);
    if (!valid && mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final filtered = _filtered;

    return AlertDialog(
      backgroundColor: p.panel,
      insetPadding: auraDialogInset(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AuraRadius.md),
        side: BorderSide(color: p.hairline),
      ),
      titlePadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.md,
        AuraSpace.md,
        AuraSpace.xs,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        0,
        AuraSpace.md,
        AuraSpace.md,
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.xs,
        AuraSpace.md,
        AuraSpace.md,
      ),
      title: Row(
        children: [
          Icon(Icons.library_books_rounded, size: 20, color: p.accent),
          const SizedBox(width: AuraSpace.xs),
          Expanded(
            child: Text(
              widget.title,
              style: sectionOf(p),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (widget.checkingDirs) ...[
            const SizedBox(width: AuraSpace.xs),
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
            ),
            const SizedBox(width: AuraSpace.xs),
          ],
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 16),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: context.touchTargetAtLeast(28),
              height: context.touchTargetAtLeast(28),
            ),
            tooltip: widget.l.dlgClose,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: AuraDialogConstraints(
        maxWidth: widget.maxWidth,
        maxHeight: widget.maxHeight,
        child: SizedBox(
          width: widget.maxWidth,
          height: widget.maxHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.showDirSectionTitle) ...[
                _sectionTitle(
                  p,
                  Icons.folder_shared_outlined,
                  widget.dirSectionTitle,
                ),
                const SizedBox(height: AuraSpace.xs),
              ],
              // UX-LIB-34：键盘弹出时折叠目录盒，把高度留给条目列表。
              if (MediaQuery.viewInsetsOf(context).bottom == 0)
              _buildDirList(p),
              const SizedBox(height: AuraSpace.sm),
              if (widget.showEntriesSectionTitle) ...[
                _sectionTitle(
                  p,
                  Icons.code_rounded,
                  widget.entriesSectionTitle,
                ),
                const SizedBox(height: AuraSpace.xs),
              ],
              _buildSearch(p),
              const SizedBox(height: AuraSpace.xs),
              Expanded(child: _buildEntryList(p, filtered)),
              if (_skipped > 0) ...[
                const SizedBox(height: AuraSpace.xs),
                Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 12, color: p.warning),
                    const SizedBox(width: 4),
                    Text(
                      widget.l.libShellSkipped(_skipped),
                      style: captionOf(p, color: p.warning),
                    ),
                  ],
                ),
              ],
              if (widget.enableSaveCurrent) ...[
                const SizedBox(height: AuraSpace.sm),
                _buildSaveNameField(p),
              ],
              const SizedBox(height: AuraSpace.sm),
              Divider(color: p.hairline, height: 1),
              const SizedBox(height: AuraSpace.sm),
              _buildFooter(p),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(AuraPalette p, IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 16, color: p.accent),
        const SizedBox(width: AuraSpace.xs),
        Text(text, style: monoOf(p, size: 12, color: p.text)),
      ],
    );
  }

  Widget _buildDirList(AuraPalette p) {
    if (_dirs.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            widget.l.libShellNoDir,
            style: captionOf(p, color: p.textDim),
          ),
        ),
      );
    }
    return Container(
      constraints: const BoxConstraints(maxHeight: 124),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline),
      ),
      child: Scrollbar(
        controller: _dirScrollCtrl,
        child: ListView.separated(
          controller: _dirScrollCtrl,
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 2),
          itemCount: _dirs.length,
          separatorBuilder: (_, _) => Divider(color: p.hairline, height: 1),
          itemBuilder: (ctx, idx) => _buildDirRow(p, _dirs[idx]),
        ),
      ),
    );
  }

  Widget _buildDirRow(AuraPalette p, ResourceDirEntry d) {
    final exists = _dirExists(d.path);
    final isSystem = d.kind == 'system';
    final selectable = widget.filterEntriesByDir;
    final selected = selectable && _selectedDir == d.path;

    final row = Container(
      constraints: BoxConstraints(minHeight: context.touchTargetAtLeast(34)),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(
        horizontal: AuraSpace.sm,
        vertical: 4,
      ),
      child: Row(
        children: [
          // EEL2 语义：目录是单选筛选器，前面给单选圈。
          if (selectable) ...[
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 15,
              color: selected ? p.accent : p.textDim,
            ),
            const SizedBox(width: 4),
          ],
          Icon(
            isSystem
                ? Icons.folder_special_outlined
                : (exists ? Icons.folder_outlined : Icons.folder_off_outlined),
            size: 15,
            color: exists
                ? (isSystem || selected ? p.accent : p.text)
                : p.error,
          ),
          const SizedBox(width: AuraSpace.xs),
          Expanded(
            child: Tooltip(
              message: d.path,
              waitDuration: const Duration(milliseconds: 600),
              child: Text(
                d.path,
                style: monoOf(
                  p,
                  size: 11,
                  color: exists ? (selected ? p.accent : p.text) : p.error,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (d.kind == 'system') _lockChip(p, widget.l.lpLibSystemInitial),
          if (d.kind == 'install') _lockChip(p, widget.l.libShellBuiltinTag),
          // L-27（2026-12-21）：fallback 目录也是只读锁定目录，补锁标
          //（此前 locked 但无任何标记，用户看不出为何不能移除）。
          if (d.kind == 'fallback')
            _lockChip(p, widget.l.libShellBuiltinTag),
          if (!exists) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: widget.l.libShellDirInvalid,
              child: Icon(
                Icons.warning_amber_rounded,
                size: 14,
                color: p.warning,
              ),
            ),
          ],
          // 锁定目录不给移除入口（系统初始 / 安装内置）
          if (!d.locked)
            IconButton(
              tooltip: widget.l.libShellRemoveDir,
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 15),
              visualDensity: VisualDensity.compact,
              color: p.error,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints(
                minWidth: context.touchTargetAtLeast(26),
                minHeight: context.touchTargetAtLeast(26),
              ),
              onPressed: () => _handleRemoveDir(d.path),
            ),
          IconButton(
            tooltip: widget.l.libShellOpenDir,
            icon: const Icon(Icons.open_in_new_rounded, size: 14),
            visualDensity: VisualDensity.compact,
            color: p.textDim,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints(
              minWidth: context.touchTargetAtLeast(26),
              minHeight: context.touchTargetAtLeast(26),
            ),
            onPressed: exists ? () => widget.onOpenDir(d.path) : null,
          ),
        ],
      ),
    );

    if (!selectable || !exists) return row;
    return InkWell(
      onTap: () => _selectDir(d.path),
      borderRadius: BorderRadius.circular(AuraRadius.sm),
      child: row,
    );
  }

  Widget _lockChip(AuraPalette p, String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: p.accent,
          ),
        ),
      );

  Widget _buildSearch(AuraPalette p) {
    // 边框口径（2026-12-15）：只设 border 时，TextField 未聚焦实际生效的是
    // Material 默认 enabledBorder（高对比 outline 色），外圈会格外显眼。
    // 这里把 border/enabledBorder/focusedBorder 三态一起降到 hairline，
    // 并给一层极淡的填充，让搜索框靠底色区分而不是靠粗边框。
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          borderSide: BorderSide(color: color, width: width),
        );
    return TextField(
                        autocorrect: false,
                        enableSuggestions: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
      controller: _searchCtrl,
      style: labelOf(p),
      onChanged: (v) => setState(() => _query = v),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: p.panelRaised.withValues(alpha: 0.5),
        prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.textDim),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear_rounded, size: 16),
                tooltip: widget.l.libClear,
                constraints: BoxConstraints.tightFor(
                  width: context.touchTargetAtLeast(32),
                  height: context.touchTargetAtLeast(32),
                ),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _query = '');
                },
              ),
        hintText: widget.l.libShellSearchHint,
        hintStyle: captionOf(p, color: p.textDim.withValues(alpha: 0.5)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AuraSpace.xs,
          vertical: AuraSpace.sm,
        ),
        border: border(p.hairline, 1),
        enabledBorder: border(p.hairline, 1),
        focusedBorder: border(p.accent.withValues(alpha: 0.55), 1),
      ),
    );
  }

  /// 分组聚合：按 group 名分组，Common（根目录直放）排最后。
  /// 返回 (组名, 是否 Common, 条目列表)，顺序稳定。
  List<({String name, bool isCommon, List<ResourceLibraryItem> items})>
      get _grouped {
    final byGroup = <String, List<ResourceLibraryItem>>{};
    for (final e in _filtered) {
      byGroup.putIfAbsent(e.group, () => <ResourceLibraryItem>[]).add(e);
    }
    final commonKey = ResourceLibraryItem.commonGroup;
    final hasCommon = byGroup.containsKey(commonKey);
    final named = byGroup.keys.where((k) => k != commonKey).toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final out =
        <({String name, bool isCommon, List<ResourceLibraryItem> items})>[
          for (final k in named) (name: k, isCommon: false, items: byGroup[k]!),
    ];
    // Common 恒排最后（和真实存在的同名子目录区分：isCommon 为 true 才是
    // 「根目录直放」；若用户真有名为 Common 的子目录，它会在 named 里
    // 以 isCommon=false 出现，两者颜色不同）。
    if (hasCommon) {
      out.add((name: commonKey, isCommon: true, items: byGroup[commonKey]!));
    }
    return out;
  }

  /// 把分组/条目/分隔线扁平化成单一列表行，交给 ListView.builder 虚拟化。
  /// 旧实现每个分组是一个 Column，会一次性构建组内全部条目；文件很多时
  /// 拖动滚动条会明显卡顿（2026-12-27 真机反馈）。
  List<_EntryRow> _buildEntryRows(
    List<({String name, bool isCommon, List<ResourceLibraryItem> items})>
        groups,
  ) {
    if (groups.length == 1 && groups.first.isCommon) {
      return [
        for (final e in groups.first.items)
          _ItemEntryRow(e, inCommon: true, indent: AuraSpace.sm),
      ];
    }
    final rows = <_EntryRow>[];
    for (final g in groups) {
      rows.add(_GroupHeaderRow(g));
      if (!_collapsedGroups.contains(g.name)) {
        for (final e in g.items) {
          rows.add(_ItemEntryRow(e, inCommon: g.isCommon));
        }
      }
      rows.add(const _DividerEntryRow());
    }
    return rows;
  }

  Widget _buildEntryList(AuraPalette p, List<ResourceLibraryItem> filtered) {
    final groups = _grouped;
    final rows = _buildEntryRows(groups);
    return Container(
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline),
      ),
      child: _loadFailed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.l.libShellLoadFailed,
                    style: captionOf(p, color: p.error),
                  ),
                  const SizedBox(height: AuraSpace.xs),
                  OutlinedButton(
                    onPressed: _reload,
                    child: Text(widget.l.libRetry),
                  ),
                ],
              ),
            )
          : _loading
          ? Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: p.accent,
                ),
              ),
            )
          : filtered.isEmpty
              ? Center(
                  child: Text(
                    _entries.isEmpty ? widget.emptyHint : widget.l.libShellNoMatch,
                    style: captionOf(p, color: p.textDim),
                    textAlign: TextAlign.center,
                  ),
                )
              : Scrollbar(
                  controller: _entryScrollCtrl,
                  child: ListView.builder(
                    controller: _entryScrollCtrl,
                    itemCount: rows.length,
                    itemBuilder: (ctx, idx) {
                      final row = rows[idx];
                      return switch (row) {
                        _GroupHeaderRow() => _buildGroupHeader(p, row.group),
                        _ItemEntryRow() => _buildItemRow(
                          p,
                          row.item,
                          row.inCommon,
                          indent: row.indent,
                        ),
                        _DividerEntryRow() =>
                          Divider(color: p.hairline, height: 1),
                      };
                    },
                  ),
                ),
    );
  }

  /// 分组标题行：可点折叠/展开；条目行由扁平列表单独构建。
  Widget _buildGroupHeader(
    AuraPalette p,
    ({String name, bool isCommon, List<ResourceLibraryItem> items}) group,
  ) {
    final collapsed = _collapsedGroups.contains(group.name);
    // Common 组：图标/文字用次级色，与真正的同名子目录区分开。
    final headerColor = group.isCommon ? p.textDim : p.accent;
    final count = group.items.length;

    return InkWell(
      onTap: () => setState(() {
        if (collapsed) {
          _collapsedGroups.remove(group.name);
        } else {
          _collapsedGroups.add(group.name);
        }
      }),
      child: Container(
        constraints: BoxConstraints(
          minHeight: context.touchTargetAtLeast(25),
        ),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(
          horizontal: AuraSpace.sm,
          vertical: 5,
        ),
        child: Row(
          children: [
            Icon(
              collapsed
                  ? Icons.chevron_right_rounded
                  : Icons.expand_more_rounded,
              size: 15,
              color: headerColor,
            ),
            const SizedBox(width: 2),
            Icon(
              group.isCommon
                  ? Icons.folder_open_rounded
                  : Icons.folder_rounded,
              size: 14,
              color: headerColor,
            ),
            const SizedBox(width: AuraSpace.xs),
            Expanded(
              child: Text(
                group.isCommon ? widget.l.libShellCommonGroup : group.name,
                style: monoOf(p, size: 11.5, color: headerColor),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // 组内条目数
            Text('$count', style: captionOf(p, color: p.textDim)),
          ],
        ),
      ),
    );
  }

  Widget _buildItemRow(
    AuraPalette p,
    ResourceLibraryItem e,
    bool inCommon, {
    double indent = AuraSpace.lg,
  }) {
    final currentPath = widget.currentItemPath;
    final current = currentPath != null &&
        ResourceLibrary.dirKey(currentPath) == ResourceLibrary.dirKey(e.path);
    final icon = current
        ? Icons.check_circle_rounded
        : (e.locked
            ? Icons.lock_outline_rounded
            : Icons.description_outlined);
    final iconColor =
        current ? p.accent : (inCommon ? p.textDim : p.accent);
    return Tooltip(
      // UX-LIB-09：长按看全名与完整路径（触屏无 hover）。
      message: '${e.name}\n${e.path}',
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: () => _handleSelectItem(e),
        child: Container(
          constraints: BoxConstraints(
            minHeight: context.touchTargetAtLeast(34),
          ),
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.fromLTRB(indent, AuraSpace.xs, AuraSpace.sm, 3),
          child: Row(
            children: [
              Tooltip(
                message: e.locked ? widget.l.libShellLockedTip : '',
                child: Icon(
                  icon,
                  size: 15,
                  color: iconColor,
                ),
              ),
            const SizedBox(width: AuraSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    e.name,
                    style: monoOf(
                      p,
                      size: 11.5,
                      color: current ? p.accent : p.text,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (e.subtitle.isNotEmpty)
                    Text(
                      e.subtitle,
                      style: captionOf(p, color: p.textDim),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildSaveNameField(AuraPalette p) {
    // 与搜索框同口径：三态边框统一降到 hairline，避免默认 enabledBorder
    // 的高对比 outline 抢视觉。
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          borderSide: BorderSide(color: color, width: width),
        );
    return TextField(
                        autocorrect: false,
                        enableSuggestions: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
      controller: _saveNameCtrl,
      style: monoOf(p, size: 12.5, color: p.text),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: p.panelRaised.withValues(alpha: 0.5),
        hintText: widget.l.libShellSaveNameHint,
        hintStyle: monoOf(
          p,
          size: 12.5,
          color: p.textDim.withValues(alpha: 0.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AuraSpace.md,
          vertical: AuraSpace.sm,
        ),
        border: border(p.hairline, 1),
        enabledBorder: border(p.hairline, 1),
        focusedBorder: border(p.accent.withValues(alpha: 0.55), 1),
      ),
    );
  }

  Widget _buildFooter(AuraPalette p) {
    // 2026-12-27 用户反馈：关闭按钮固定右对齐，其余操作按钮左对齐；
    // 左侧按钮在自身 Wrap 内折行，窄屏不挤爆。
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.start,
            spacing: AuraSpace.sm,
            runSpacing: AuraSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.enableSaveCurrent)
                AuraChip(
                  widget.saveButtonLabel,
                  icon: Icons.save_outlined,
                  onTap: _handleSave,
                ),
              if (widget.showImportFile)
                OutlinedButton.icon(
                  onPressed: _handleImportFile,
                  icon: const Icon(Icons.file_open_outlined, size: 15),
                  label: Text(widget.importFileLabel),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.accent,
                    side: BorderSide(color: p.accent.withValues(alpha: 0.4)),
                    minimumSize: Size(96, context.touchTargetAtLeast(34)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AuraSpace.md,
                    ),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _handleImportDir,
                icon: const Icon(Icons.create_new_folder_rounded, size: 15),
                label: Text(widget.importDirLabel),
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.accent,
                  side: BorderSide(color: p.accent.withValues(alpha: 0.4)),
                  minimumSize: Size(110, context.touchTargetAtLeast(34)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AuraSpace.md,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AuraSpace.sm),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          style: FilledButton.styleFrom(
            minimumSize: Size(84, context.touchTargetAtLeast(34)),
            padding: const EdgeInsets.symmetric(horizontal: AuraSpace.md),
          ),
          child: Text(widget.closeLabel),
        ),
      ],
    );
  }
}
