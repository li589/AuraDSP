// resource_library_dialog.dart — VDC / 卷积脉冲「资源库」选择对话框。
//
// 业主口径（2026-12-15 晚）：与 EEL2 脚本库共用同一套视觉结构
// （基类 ui/resource_library_shell.dart），差异只有三点：
//   * 显示「目录」小节标题（EEL2 不显示）
//   * 不显示条目小节标题（EEL2 显示「脚本列表」）
//   * 不启用「保存当前」：没有名称输入框、没有「保存当前」按钮
// 底部固定一行：[导入目录] …… [关闭]。
//
// 目录构成：系统初始（App 指定默认，锁定）+ 安装内置（打包 resources，
// 锁定）+ 用户添加（可移除）。
//
// 安全：目录添加统一走 AuraPathPickerDialog（Android 手输可用，绕开 SAF
// 目录无真实路径的限制）；目录存在性走 ResourceGate.directoryExists。
//
// 文案：全部经 AppLocalizations，本文件不含任何硬编码文字。
import 'package:material_ui/material_ui.dart';

import '../core/io/builtin_dirs.dart';
import '../core/selection/resource_library.dart';
import '../l10n/gen/app_localizations.dart';
import '../platform/adapters.dart';
import 'path_picker_dialog.dart';
import 'resource_library_shell.dart';

/// 打开资源库对话框，返回选中的条目（取消返回 null）。
Future<ResourceLibraryEntry?> showResourceLibraryDialog({
  required BuildContext context,
  required ResourceLibrarySpec spec,
  String? initialPath,
}) {
  final l = AppLocalizations.of(context)!;
  return showDialog<ResourceLibraryEntry>(
    context: context,
    barrierDismissible: true,
    builder: (_) => ResourceLibraryDialog(
      spec: spec,
      l10n: l,
      initialPath: initialPath,
    ),
  );
}

/// 资源库对话框：继承通用基类，差异全在构造参数与四个钩子。
class ResourceLibraryDialog extends ResourceLibraryShell {
  ResourceLibraryDialog({
    super.key,
    required AppLocalizations l10n,
    required this.spec,
    this.initialPath,
  }) : super(
          l: l10n,
          title: spec.displayName.isEmpty ? l10n.libResKindGeneric : spec.displayName,
          dirsProvider: () => _dirsFor(spec),
          entriesProvider: (dir) async => (
            items: _entriesFor(spec, l10n),
            skipped: 0,
          ),
          showDirSectionTitle: true,
          dirSectionTitle: l10n.libShellSectionDir,
          showEntriesSectionTitle: false,
          enableSaveCurrent: false,
          importDirLabel: l10n.libShellImportDir,
          closeLabel: l10n.dlgClose,
          emptyHint: l10n.libShellNoEntry,
          maxWidth: 760,
          maxHeight: 560,
        );

  final ResourceLibrarySpec spec;
  final String? initialPath;

  /// 目录行：系统初始（spec.builtinDir，锁定）→ 安装内置（锁定）→ 用户。
  static List<ResourceDirEntry> _dirsFor(ResourceLibrarySpec spec) {
    final rows = <ResourceDirEntry>[];
    final systemPath = spec.builtinDir;
    if (systemPath != null && systemPath.isNotEmpty) {
      rows.add(ResourceDirEntry(path: systemPath, kind: 'system'));
    }
    final install = BuiltinDirs.load()[spec.kind];
    if (install != null && install.isNotEmpty && install != systemPath) {
      rows.add(ResourceDirEntry(path: install, kind: 'install'));
    }
    for (final d in ResourceLibrary.customDirs(spec)) {
      rows.add(ResourceDirEntry(path: d, kind: 'user'));
    }
    return rows;
  }

  static List<ResourceLibraryItem> _entriesFor(
    ResourceLibrarySpec spec,
    AppLocalizations l,
  ) {
    return ResourceLibrary.scan(spec)
        .map((e) => ResourceLibraryItem(
              name: e.name,
              path: e.path,
              locked: e.isBuiltin,
              group: e.group,
              subtitle:
                  '${e.isBuiltin ? l.libShellSourceBuiltin : l.libShellSourceUser}'
                  ' · ${_fmtSize(e.bytes)} · ${_fmtDate(e.modified)}',
            ))
        .toList(growable: false);
  }

  static String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _fmtSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Future<void> onImportDir(BuildContext context) async {
    final picked = await AuraPathPickerDialog.show(
      context,
      title: l.libShellAddDirTitle,
      mode: ResourcePickMode.directory,
      memorySlot: 'library.${spec.kind}',
    );
    if (!context.mounted) return;
    final trimmed = (picked ?? '').trim();
    if (trimmed.isEmpty) return;
    if (!ResourceLibrary.addDir(spec, trimmed)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(l.libShellDirAlreadyAdded),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Future<void> onRemoveDir(String path) async {
    ResourceLibrary.removeDir(spec, path);
  }

  @override
  void onSelectItem(BuildContext context, ResourceLibraryItem item) {
    final hit = ResourceLibrary.scan(spec)
        .cast<ResourceLibraryEntry?>()
        .firstWhere((e) => e?.path == item.path, orElse: () => null);
    Navigator.of(context).pop(hit);
  }

  @override
  void onOpenDir(String path) {
    PlatformAdapters.instance.shell.openPath(path);
  }
}
