part of '../settings_page.dart';

/*
 * settings_appearance_tab.dart — 外观设置页
 * 包含：主题配色选择、界面语言切换
 */

List<Widget> buildAppearanceTab(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  final featured = const [
    AuraThemeId.auraDark,
    AuraThemeId.auraLight,
    AuraThemeId.aurora,
  ];
  final shown = featured.contains(model.themeId)
      ? featured
      : [AuraThemeId.auraDark, AuraThemeId.auraLight, model.themeId];

  return [
    // 1. 配色
    SectionCard(
      title: l.theme,
      keepCompactTrailingInline: true,
      trailing: IconButton(
        key: const ValueKey('settings.themeMore'),
        icon: const Icon(Icons.add_rounded, size: 18),
        tooltip: l.themeMore,
        visualDensity: VisualDensity.compact,
        color: p.accent,
        onPressed: () => _showThemeGallery(context, model),
      ),
      child: Row(
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(width: AuraSpace.md),
            Expanded(
              child: _ThemeCard(
                key: ValueKey('themeCard.${shown[i].name}'),
                name: shown[i].labelOf(l),
                selected: model.themeId == shown[i],
                swatch: _themeSwatch(shown[i]),
                onTap: () => model.setTheme(shown[i]),
              ),
            ),
          ],
        ],
      ),
    ),

    // 2. 氛围背景
    SectionCard(
      title: l.ambient,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.ambientLabel, style: labelOf(p, size: 12)),
                const SizedBox(height: 2),
                Text(l.ambientHint, style: captionOf(p, color: p.textDim)),
              ],
            ),
          ),
          const SizedBox(width: AuraSpace.sm),
          AuraSwitch(
            value: model.ambientOn,
            onChanged: (v) => model.setAmbientOn(v),
          ),
        ],
      ),
    ),

    // 3. 语言
    SectionCard(
      title: l.language,
      child: AuraSegmented<String>(
        segments: const [
          // l10n-ignore: 语言自称不翻译（各语言显示自己的名字）
          AuraSegment('zh', '简体中文'),
          AuraSegment('en', 'English'),
          // l10n-ignore: 语言自称不翻译
          AuraSegment('ja', '日本語'),
        ],
        selected: model.locale.languageCode,
        onChanged: (v) => model.setLocale(Locale(v)),
      ),
    ),
  ];
}


List<Color> _themeSwatch(AuraThemeId id) {
  final p = id.palette;
  return [p.bg, p.panel, p.accent];
}

Future<void> _showThemeGallery(BuildContext context, AppModel model) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _ThemeGalleryDialog(model: model),
  );
}

class _ThemeGalleryDialog extends StatelessWidget {
  final AppModel model;
  const _ThemeGalleryDialog({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return AlertDialog(
      backgroundColor: p.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AuraRadius.md),
        side: BorderSide(color: p.hairline),
      ),
      titlePadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.md,
        AuraSpace.xs,
        AuraSpace.xs,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        0,
        AuraSpace.md,
        AuraSpace.md,
      ),
      title: Row(
        children: [
          Icon(Icons.palette_outlined, size: 20, color: p.accent),
          const SizedBox(width: AuraSpace.xs),
          Expanded(child: Text(l.themeGalleryTitle, style: sectionOf(p))),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 16),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: context.touchTargetAtLeast(28),
              height: context.touchTargetAtLeast(28),
            ),
            tooltip: l.dlgClose,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.themeGalleryHint, style: captionOf(p, color: p.textDim)),
            const SizedBox(height: AuraSpace.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: SingleChildScrollView(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 420 ? 2 : 1;
                    const gap = AuraSpace.sm;
                    final cardWidth =
                        (constraints.maxWidth - gap * (columns - 1)) / columns;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final id in AuraThemeId.values)
                          SizedBox(
                            width: cardWidth,
                            child: _ThemeCard(
                              key: ValueKey('themeGallery.${id.name}'),
                              name: id.labelOf(l),
                              selected: model.themeId == id,
                              swatch: _themeSwatch(id),
                              onTap: () {
                                model.setTheme(id);
                                Navigator.of(context).pop();
                              },
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
