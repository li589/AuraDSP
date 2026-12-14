/// 预设面板（[用户裁定 2026-11-30]）：原效果器页底部常驻的预设卡片迁出为
/// 独立弹窗，由顶栏按钮随处唤起——选/存预设不再需要滚到页面最底部。
///
/// 行为口径：
/// - 列表分出厂/用户两组，点击即应用；
/// - 「当前应用」高亮 = 名字匹配且未偏离：`presetDirty` 时一律不高亮，
///   即改动后自动取消选中（用户裁定：不显示"已修改"徽标）；
/// - 保存沿用旧卡片的语义（同名覆盖有明示），删除走二次确认。
library;

import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/notice.dart';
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

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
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

    return Container(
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
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AuraSpace.xl, AuraSpace.lg, AuraSpace.md, AuraSpace.sm),
            child: Row(
              children: [
                Icon(Icons.bookmarks_outlined, size: 16, color: p.accent),
                const SizedBox(width: AuraSpace.sm),
                Text(l.presetTitle, style: sectionOf(p)),
                const Spacer(),
                IconButton(
                  tooltip: l.dlgCancel,
                  icon: Icon(Icons.close_rounded, size: 18, color: p.textDim),
                  onPressed: () => Navigator.of(context).pop(),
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
    final selected = !m.presetDirty && m.activePresetName == item.name;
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
            m.loadPreset(item);
            _reload();
            m.postNotice(
              item.isFactory
                  ? l.presetLoadedFactory(item.name)
                  : l.presetLoadedUser(item.name),
            );
          },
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
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      if (!await _confirmDelete(item)) return;
                      final deleted = PresetLibrary.deletePreset(item);
                      if (!context.mounted) return;
                      _reload();
                      m.postNotice(
                        deleted ? l.presetDeleted : l.presetDeleteFail,
                        level: deleted ? NoticeLevel.info : NoticeLevel.error,
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.close_rounded,
                          size: 13, color: p.textDim),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _saveRow(
      BuildContext context, AppModel m, AppLocalizations l, AuraPalette p) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _saveNameCtrl,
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
        FilledButton.icon(
          onPressed: () {
            final name = _saveNameCtrl.text.trim();
            if (name.isEmpty) return;
            // 同名保存 = 覆盖（预设身份由名称决定），必须让用户看到这一点。
            final overwriting =
                _presets.any((e) => !e.isFactory && e.name == name);
            final ok = m.saveAsUserPreset(name);
            if (ok) _saveNameCtrl.clear();
            _reload();
            m.postNotice(
              !ok
                  ? l.presetSaveFail
                  : overwriting
                      ? l.presetOverwritten(name)
                      : l.presetSaved,
              level: ok ? NoticeLevel.info : NoticeLevel.error,
            );
          },
          icon: const Icon(Icons.save_alt_rounded, size: 15),
          label: Text(l.presetSave),
        ),
      ],
    );
  }
}
