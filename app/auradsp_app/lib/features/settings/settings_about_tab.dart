part of '../settings_page.dart';

/*
 * settings_about_tab.dart — 关于页（2026-11-09 新增）
 * 包含：版本/形态、开源地址、开源协议、赞助（预留）、参考项目外链。
 * 外链统一经 ShellOpenPort.openUrl 交系统默认浏览器；失败走
 * 通用通知（NoticeHost）。参考项目按「用途: 项目名」逐条列出，
 * 第二行是只读链接文本，仅最右侧跳转按钮可点击（2026-12-04 用户裁定）。
 */

/// 参考项目登记：用途走 l10n（多语言），名称/地址/协议保持原文。
/// 只收录许可证明确、可合法参考的项目；All Rights Reserved、
/// 无 LICENSE 或专有协议的项目不进入此表。
typedef _RefProject = ({
  String Function(AppLocalizations) usage,
  String name,
  String url,
  String license,
});

final List<_RefProject> _kRefProjects = [
  // —— 已实际收编/构建进本软件 ——
  (
    usage: (l) => l.aboutUsageCoreDsp,
    name: 'JamesDSP (libjamesdsp)',
    url: 'https://github.com/james34602/JamesDSPManager',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsageLinux,
    name: 'JDSP4Linux',
    url: 'https://github.com/Audio4Linux/JDSP4Linux',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsagePluginStandard,
    name: 'CLAP',
    url: 'https://github.com/free-audio/clap',
    license: 'MIT',
  ),
  (
    usage: (l) => l.aboutUsagePluginHost,
    name: 'Steinberg VST3 SDK',
    url: 'https://github.com/steinbergmedia/vst3sdk',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsagePluginCompat,
    name: 'vst2sdk (Xaymar)',
    url: 'https://github.com/Xaymar/vst2sdk',
    license: 'BSD-3-Clause',
  ),
  // —— 架构与算法参考（许可证明确、无版权风险） ——
  (
    usage: (l) => l.aboutUsageAndroid,
    name: 'RootlessJamesDSP',
    url: 'https://github.com/timschneeb/RootlessJamesDSP',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsageAndroid,
    name: 'RootJamesDSP',
    url: 'https://github.com/ShadoV90/RootJamesDSP',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsagePluginHost,
    name: 'element',
    url: 'https://github.com/kushview/element',
    license: 'Apache-2.0',
  ),
  (
    usage: (l) => l.aboutUsageApo,
    name: 'equalizerAPO64',
    url: 'https://github.com/TheFireKahuna/equalizerAPO64',
    license: 'GPL-2.0 / LGPL',
  ),
  (
    usage: (l) => l.aboutUsageDspAlgo,
    name: 'lsp-plugins',
    url: 'https://github.com/lsp-plugins/lsp-plugins',
    license: 'LGPL-3.0+',
  ),
  (
    usage: (l) => l.aboutUsageChain,
    name: 'pulseeffects',
    url: 'https://github.com/mikhailnov/pulseeffects',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsageApo,
    name: 'tympan-apo',
    url: 'https://github.com/penta2himajin/tympan-apo',
    license: 'MIT OR Apache-2.0',
  ),
  (
    usage: (l) => l.aboutUsageSpatial,
    name: 'virtual-surround-sound',
    url: 'https://github.com/nnyj/virtual-surround-sound',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsageVirtualDriver,
    name: 'Virtual-Audio-Driver',
    url: 'https://github.com/VirtualDrivers/Virtual-Audio-Driver',
    license: 'MIT',
  ),
  (
    usage: (l) => l.aboutUsageAsioSync,
    name: 'SynchronousAudioRouter',
    url: 'https://github.com/eiz/SynchronousAudioRouter',
    license: 'GPL-3.0',
  ),
  (
    usage: (l) => l.aboutUsageVisualizer,
    name: 'cava',
    url: 'https://github.com/karlstav/cava',
    license: 'MIT',
  ),
  (
    usage: (l) => l.aboutUsageMilkdrop,
    name: 'projectM',
    url: 'https://github.com/projectM-visualizer/projectm',
    license: 'LGPL-2.1',
  ),
  (
    usage: (l) => l.aboutUsageAppRef,
    name: 'FxSound',
    url: 'https://github.com/fxsound2/fxsound-app',
    license: 'AGPL-3.0',
  ),
];

Future<void> _openAboutLink(
  BuildContext context,
  AppModel model,
  AppLocalizations l,
  String url,
) async {
  final ok = await PlatformAdapters.instance.shell.openUrl(url);
  if (!ok) {
    model.postNotice(l.aboutOpenFailed, level: NoticeLevel.warning);
  }
}

List<Widget> buildAboutTab(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);

  Widget linkRow({
    required String title,
    required String url,
    String? trailing,
  }) {
    return InkWell(
      onTap: () => _openAboutLink(context, model, l, url),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: labelOf(p)),
                  const SizedBox(height: 2),
                  Text(
                    url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: monoOf(p, size: 10, color: p.accent),
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              Text(trailing, style: monoOf(p, size: 10, color: p.textDim)),
              const SizedBox(width: AuraSpace.sm),
            ],
            Icon(Icons.open_in_new_rounded, size: 14, color: p.textDim),
          ],
        ),
      ),
    );
  }

  /// 参考项目行：第一行「用途: 项目名」，第二行只读链接；
  /// 最右为跳转按钮，其左侧是协议（用户 2026-12-04 裁定）。
  Widget refRow(_RefProject project) {
    // UX-SET-06：整行可点与链接行统一，URL 省略不挤行。
    return InkWell(
      onTap: () => _openAboutLink(context, model, l, project.url),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${project.usage(l)}: ${project.name}', style: labelOf(p)),
                const SizedBox(height: 2),
                Text(
                  project.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoOf(p, size: 10, color: p.accent),
                ),
              ],
            ),
          ),
          const SizedBox(width: AuraSpace.sm),
          Text(project.license, style: monoOf(p, size: 10, color: p.textDim)),
          const SizedBox(width: 4),
          InkWell(
            onTap: () => _openAboutLink(context, model, l, project.url),
            borderRadius: BorderRadius.circular(14),
            child: ConstrainedBox(
              constraints: context.usesTouchInput
                  ? const BoxConstraints(
                      minWidth: AuraTouchTargets.iconButton,
                      minHeight: AuraTouchTargets.iconButton,
                    )
                  : const BoxConstraints(),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.open_in_new_rounded,
                    size: 14,
                    color: p.textDim,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  return [
    // 1. 应用信息
    SectionCard(
      title: 'AuraDSP',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _InfoRow(l.aboutVersion, 'v$kAppVersion'),
          _InfoRow(l.aboutDeveloper, 'AuraDSP Project'),
          _InfoRow(l.aboutForm, PlatformProfile.formLabel),
        ],
      ),
    ),

    // 2. 开源协议与地址
    SectionCard(
      title: l.aboutLicense,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          linkRow(
            title: kAppLicenseName,
            url: '$kAppRepoUrl/blob/main/LICENSE',
            trailing: 'GPL-3.0',
          ),
          const SizedBox(height: AuraSpace.sm),
          linkRow(title: l.aboutRepo, url: kAppRepoUrl),
        ],
      ),
    ),

    // 3. 赞助 / 打赏（预留位：链接与二维码尚未提供）
    SectionCard(
      title: l.aboutDonateTitle,
      child: Row(
        children: [
          Icon(Icons.qr_code_2_rounded, size: 20, color: p.textDim),
          const SizedBox(width: AuraSpace.sm),
          Expanded(
            child: Text(
              l.aboutDonatePlaceholder,
              style: captionOf(p, color: p.textDim),
            ),
          ),
        ],
      ),
    ),

    // 4. 参考项目（放最后；仅收录许可证明确的合法参考）
    SectionCard(
      title: l.aboutRefs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < _kRefProjects.length; i++) ...[
            if (i > 0) const SizedBox(height: AuraSpace.sm),
            refRow(_kRefProjects[i]),
          ],
        ],
      ),
    ),
  ];
}
