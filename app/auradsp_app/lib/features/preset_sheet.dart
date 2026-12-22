/// 预设面板（[用户裁定 2026-11-30]）：原效果器页底部常驻的预设卡片迁出为
/// 独立弹窗，由顶栏按钮随处唤起——选/存预设不再需要滚到页面最底部。
///
/// 行为口径：
/// - 列表分出厂/用户两组，点击即应用；
/// - 「当前应用」高亮 = （名字+阵营）匹配且未偏离：`presetDirty` 时一律不高亮，
///   即改动后自动取消选中（用户裁定：不显示"已修改"徽标）；面板打开期间
///   监听 model，身份或脏标记变化即刷新；
/// - 保存沿用旧卡片的语义（同名覆盖有明示），删除走二次确认。
library;

import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/presets.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import '../l10n/gen/app_localizations.dart';

/// 打开预设面板。
Future<void> showPresetSheet(BuildContext context, AppModel model) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    // M-15（2026-12-21）：禁用下滑关闭。下滑由 BottomSheet 直接 pop，
    // 绕过 PopScope 与 _requestClose 的丢弃确认——已输入未保存名字时
    // 会静默丢失输入。关闭入口统一走关闭按钮 / 把手点击 / 返回键。
    enableDrag: false,
    // UX-SHELL-27：宽屏限宽居中，不横贯整窗。
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => PresetSheet(model: model),
  );
}

class PresetSheet extends StatefulWidget {
  final AppModel model;
  const PresetSheet({super.key, required this.model});

  @override
  State<PresetSheet> createState() => _PresetSheetState();
}

class _PresetSheetState extends State<PresetSheet> {
  final _saveNameCtrl = TextEditingController();
  List<AuraPreset> _presets = [];

  /// UX-SHELL-34：面板打开期间的反馈走面板内嵌条——全局 SnackBar 在
  /// 模态面板之下被遮住，4 秒过期后用户什么都没看到。
  String? _feedback;
  bool _feedbackError = false;

  /// 已确认放弃输入/正在主动关闭时放行 PopScope（UX-SHELL-36）。
  bool _allowClose = false;

  /// 面板监听 model（APP2-24 残余，2026-12-21）：打开期间 presetDirty /
  /// 活跃预设身份变化（异步恢复、删除后的 forgetActivePresetIf 等）即刷新，
  /// 不再只靠手动 _reload()。model 通知很密（逐参数 / 频谱 / 表头），只在
  /// 身份三元组变化时才重建。
  late bool _seenDirty;
  late String? _seenName;
  late bool? _seenFactory;

  bool get _hasUnsavedName => _saveNameCtrl.text.trim().isNotEmpty;

  void _onModelChanged() {
    final m = widget.model;
    if (m.presetDirty == _seenDirty &&
        m.activePresetName == _seenName &&
        m.activePresetIsFactory == _seenFactory) {
      return;
    }
    setState(() {
      _seenDirty = m.presetDirty;
      _seenName = m.activePresetName;
      _seenFactory = m.activePresetIsFactory;
    });
  }

  void _showFeedback(String text, {bool error = false}) {
    setState(() {
      _feedback = text;
      _feedbackError = error;
    });
  }

  Future<bool> _confirmDiscard() async {
    final l = l10nOf(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final p = paletteOf(ctx);
        return AlertDialog(
          backgroundColor: p.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.md),
            side: BorderSide(color: p.hairline),
          ),
          title: Text(l.shellPresetDiscardTitle, style: sectionOf(p)),
          content: Text(l.shellPresetDiscardBody, style: labelOf(p)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l.dlgCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l.shellPresetDiscardAction),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  Future<void> _requestClose() async {
    if (_hasUnsavedName && !await _confirmDiscard()) return;
    if (!mounted) return;
    _allowClose = true;
    Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    final m = widget.model;
    _seenDirty = m.presetDirty;
    _seenName = m.activePresetName;
    _seenFactory = m.activePresetIsFactory;
    m.addListener(_onModelChanged);
    _reload();
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModelChanged);
    _saveNameCtrl.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _presets = PresetLibrary.listAll();
    });
  }

  Future<bool> _confirmDelete(AuraPreset item) async {
    final l = l10nOf(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final p = paletteOf(ctx);
        return AlertDialog(
          backgroundColor: p.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.md),
            side: BorderSide(color: p.hairline),
          ),
          title: Text(l.presetDeleteTitle, style: sectionOf(p)),
          content: Text('${item.name}\n${l.presetDeleteBody}', style: labelOf(p)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l.dlgCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: p.error),
              child: Text(l.presetDeleteAction),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final factory = _presets.where((e) => e.isFactory).toList();
    final user = _presets.where((e) => !e.isFactory).toList();
    final m = widget.model;

    // ValueListenableBuilder 让 canPop 随输入即时更新（否则打字后
    // canPop 仍是旧值，下滑直接丢输入）。
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _saveNameCtrl,
      builder: (_, value, child) => PopScope(
      canPop: _allowClose || value.text.trim().isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        final discard = await _confirmDiscard();
        if (!mounted || !discard) return;
        _allowClose = true;
        navigator.pop();
      },
      child: Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AuraRadius.lg),
        ),
        border: Border.all(color: p.hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // M-15（2026-12-21）：把手是可视的关闭入口——面板已禁用下滑
          // 关闭（下滑会绕过丢弃确认），点击把手走 _requestClose。
          // RV22-APP-41：触屏命中高抬到 44；InkWell 可键盘聚焦
          // （Enter/Space 激活），中心条仍 36×4。
          Semantics(
            button: true,
            label: l.dlgClose,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: const ValueKey('presetSheet.handle'),
                onTap: _requestClose,
                child: SizedBox(
                  width: double.infinity,
                  height: context.touchTargetAtLeast(32),
                  child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AuraSpace.xl, AuraSpace.md, AuraSpace.md, AuraSpace.sm),
            child: Row(
              children: [
                Icon(Icons.bookmarks_outlined, size: 16, color: p.accent),
                const SizedBox(width: AuraSpace.sm),
                Text(l.presetTitle, style: sectionOf(p)),
                const Spacer(),
                IconButton(
                  tooltip: l.dlgClose,
                  icon: Icon(Icons.close_rounded, size: 18, color: p.textDim),
                  onPressed: _requestClose,
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                  AuraSpace.xl, 0, AuraSpace.xl, AuraSpace.md),
              shrinkWrap: true,
              children: [
                _groupHeader(p, l.presetFactoryTitle,
                    Icons.music_note_rounded, p.accent2),
                for (final item in factory)
                  _presetRow(context, m, l, p, item, deletable: false),
                const SizedBox(height: AuraSpace.md),
                _groupHeader(p, l.presetUserTitle,
                    Icons.folder_shared_rounded, p.accent2),
                if (user.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AuraSpace.xs),
                    child: Text(l.presetUserEmpty,
                        style: captionOf(p, color: p.textDim)),
                  )
                else
                  for (final item in user)
                    _presetRow(context, m, l, p, item, deletable: true),
              ],
            ),
          ),
          if (_feedback != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AuraSpace.xl, AuraSpace.xs, AuraSpace.xl, 0),
              child: Row(
                children: [
                  Icon(
                    _feedbackError
                        ? Icons.error_outline
                        : Icons.check_circle_outline,
                    size: 15,
                    color: _feedbackError ? p.error : p.accent,
                  ),
                  const SizedBox(width: AuraSpace.sm),
                  Expanded(
                    child: Text(
                      _feedback!,
                      style: captionOf(p,
                          color: _feedbackError ? p.error : p.text),
                    ),
                  ),
                ],
              ),
            ),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: p.hairline)),
              color: p.panel,
            ),
            padding: EdgeInsets.fromLTRB(
              AuraSpace.xl,
              AuraSpace.sm,
              AuraSpace.xl,
              AuraSpace.md +
                  MediaQuery.paddingOf(context).bottom +
                  MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: _saveRow(context, m, l, p),
          ),
        ],
      ),
      ),
      ),
      child: const SizedBox.shrink(),
    );
  }

  Widget _groupHeader(
      AuraPalette p, String title, IconData icon, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AuraSpace.xs, top: AuraSpace.xs),
      child: Row(
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(title, style: monoOf(p, size: 11, color: color)),
        ],
      ),
    );
  }

  Widget _presetRow(
    BuildContext context,
    AppModel m,
    AppLocalizations l,
    AuraPalette p,
    AuraPreset item, {
    required bool deletable,
  }) {
    // [用户裁定 2026-11-30] 改动后自动取消选中：presetDirty 时不高亮任何项，
    // 也不显示"已修改"徽标（保持列表干净）。
    // APP2-24 残余（2026-12-21）：高亮按（名字+阵营）。只按名字比较时，
    // 存量/手工拷入用户目录的同名文件会让出厂/用户两行同时高亮。阵营未知
    // （旧会话没有该字段）时退回只按名字匹配。
    final selected = !m.presetDirty &&
        m.activePresetName == item.name &&
        (m.activePresetIsFactory == null ||
            m.activePresetIsFactory == item.isFactory);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected
            ? p.accent.withValues(alpha: 0.14)
            : p.panelRaised.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          hoverColor: p.accent.withValues(alpha: 0.08),
          onTap: () {
            final skipped = m.loadPreset(item);
            if (skipped > 0) {
              // 部分应用（systemFx 未映射效果/坏节）不得谎报「已载入」：
              // 留在面板内说明，避免用户以为整套参数已生效。
              _showFeedback(l.presetPartialApplied(item.name), error: true);
              return;
            }
            // UX-SHELL-34：先关面板再发通知，否则通知被面板遮住过期。
            _allowClose = true;
            Navigator.of(context).pop();
            m.postNotice(
              item.isFactory
                  ? l.presetLoadedFactory(item.name)
                  : l.presetLoadedUser(item.name),
            );
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AuraSpace.md, vertical: AuraSpace.sm),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.bookmark_border_rounded,
                  size: 15,
                  color: selected ? p.accent : p.textDim,
                ),
                const SizedBox(width: AuraSpace.sm),
                if (context.isCompactWidth)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          item.name,
                          style: labelOf(p),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (item.description.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            item.description,
                            style: captionOf(p, color: p.textDim),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  )
                else ...[
                  Expanded(
                    child: Text(
                      item.name,
                      style: labelOf(p),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (item.description.isNotEmpty)
                    Flexible(
                      child: Text(
                        item.description,
                        style: captionOf(p, color: p.textDim),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                if (deletable) ...[
                  const SizedBox(width: AuraSpace.sm),
                  // UX-SHELL-07：命中盒 44、删除图标与关闭区分、带语义。
                  Tooltip(
                    message: l.presetDeleteAction,
                    child: Semantics(
                      button: true,
                      label: l.presetDeleteAction,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          if (!await _confirmDelete(item)) return;
                          final deleted = PresetLibrary.deletePreset(item);
                          if (!context.mounted) return;
                          if (deleted) m.forgetActivePresetIf(item.name);
                          _reload();
                          _showFeedback(
                            deleted ? l.presetDeleted : l.presetDeleteFail,
                            error: !deleted,
                          );
                        },
                        child: SizedBox(
                          width: context.touchTargetAtLeast(28),
                          height: context.touchTargetAtLeast(28),
                          child: Center(
                            child: Icon(Icons.delete_outline_rounded,
                                size: 16, color: p.textDim),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }

  /// 保存：空名不执行（按钮置灰，UX-SHELL-11）；同名覆盖事前确认
  /// （UX-SHELL-34）；成功关面板再发通知，失败留在面板内嵌反馈。
  Future<void> _save(AppModel m, AppLocalizations l) async {
    final name = _saveNameCtrl.text.trim();
    if (name.isEmpty) return;
    final overwriting =
        _presets.any((e) => !e.isFactory && e.name == name);
    if (overwriting) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final p = paletteOf(ctx);
          return AlertDialog(
            backgroundColor: p.panel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AuraRadius.md),
              side: BorderSide(color: p.hairline),
            ),
            title: Text(l.shellPresetOverwriteTitle, style: sectionOf(p)),
            content:
                Text(l.shellPresetOverwriteBody(name), style: labelOf(p)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l.dlgCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l.shellPresetOverwriteAction),
              ),
            ],
          );
        },
      );
      if (confirmed != true || !mounted) return;
    }
    final saved = m.saveAsUserPreset(name);
    if (saved == null) {
      _showFeedback(l.presetSaveFail, error: true);
      return;
    }
    _saveNameCtrl.clear();
    _allowClose = true;
    Navigator.of(context).pop();
    if (saved != name) {
      m.postNotice(l.presetSavedAs(saved));
    } else {
      m.postNotice(overwriting ? l.presetOverwritten(name) : l.presetSaved);
    }
  }

  Widget _saveRow(
      BuildContext context, AppModel m, AppLocalizations l, AuraPalette p) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _saveNameCtrl,
            // UX-SHELL-36：回车即保存。
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(m, l),
            decoration: InputDecoration(
              hintText: l.presetSaveHint,
              hintStyle: captionOf(p),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: AuraSpace.md, vertical: AuraSpace.sm),
              filled: true,
              fillColor: p.panelRaised,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AuraRadius.sm),
                borderSide: BorderSide(color: p.hairline),
              ),
            ),
          ),
        ),
        const SizedBox(width: AuraSpace.sm),
        // UX-SHELL-11：空名时按钮置灰，不再静默无反应。
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _saveNameCtrl,
          builder: (_, value, _) => FilledButton.icon(
            onPressed:
                value.text.trim().isEmpty ? null : () => _save(m, l),
            icon: const Icon(Icons.save_alt_rounded, size: 15),
            label: Text(l.presetSave),
          ),
        ),
      ],
    );
  }
}
