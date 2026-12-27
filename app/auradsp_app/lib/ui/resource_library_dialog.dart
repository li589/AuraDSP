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
// 安全：目录/文件选择统一走 AuraPathPickerDialog 与 ResourcePicker。
// Android 的 SAF 文件选择会把内容复制为真实缓存路径；目录树无真实路径，
// 因此该平台隐藏系统目录选择按钮，但仍可手输 App 可访问的绝对路径。
//
// 文案：全部经 AppLocalizations，本文件不含任何硬编码文字。
import 'package:material_ui/material_ui.dart';

import '../core/io/builtin_dirs.dart';
import '../core/notice.dart';
import '../core/selection/resource_library.dart';
import '../core/state.dart';
import '../l10n/gen/app_localizations.dart';
import '../platform/adapters.dart';
import '../platform/platform_profile.dart';
import 'path_picker_dialog.dart';
import 'resource_library_shell.dart';

/// 打开资源库对话框，返回选中的条目（取消返回 null）。
Future<ResourceLibraryEntry?> showResourceLibraryDialog({
  required BuildContext context,
  required AppModel model,
  required ResourceLibrarySpec spec,
  String? initialPath,
}) {
  final l = AppLocalizations.of(context)!;
  return showDialog<ResourceLibraryEntry>(
    context: context,
    barrierDismissible: true,
    builder: (_) => ResourceLibraryDialog(
      model: model,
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
    required this.model,
    required this.spec,
    this.initialPath,
  }) : super(
          l: l10n,
          title: spec.displayName.isEmpty ? l10n.libResKindGeneric : spec.displayName,
          dirsProvider: () => _dirsFor(spec),
          entriesProvider: (dir) async => (
            items: _entriesFor(spec, l10n, dir),
            skipped: 0,
          ),
          showDirSectionTitle: true,
          dirSectionTitle: l10n.libShellSectionDir,
          showEntriesSectionTitle: false,
          enableSaveCurrent: false,
          showImportFile: true,
          importFileLabel: spec.kind == 'ddc'
              ? l10n.ddcLoadVdc
              : l10n.convLoadIr,
          importDirLabel: l10n.libShellImportDir,
          currentItemPath: initialPath,
          closeLabel: l10n.dlgClose,
          emptyHint: l10n.libShellNoEntry,
          maxWidth: 760,
          maxHeight: 560,
          // 2026-12-27 真机反馈：VDC/卷积库与 EEL2 脚本库一致，目录前给单选
          // 圆点，点目录只列该目录条目。
          filterEntriesByDir: true,
        );

  final AppModel model;
  final ResourceLibrarySpec spec;
  final String? initialPath;

  /// 目录行：系统初始（spec.builtinDir，锁定）→ 安装内置（锁定）→ 用户。
  static List<ResourceDirEntry> _dirsFor(ResourceLibrarySpec spec) {
    final rows = <ResourceDirEntry>[];
    final seen = <String>{};
    void add(String? path, String kind) {
      if (path == null || path.isEmpty) return;
      if (!seen.add(ResourceLibrary.dirKey(path))) return;
      rows.add(ResourceDirEntry(path: path, kind: kind));
    }

    add(spec.builtinDir, 'system');
    for (final d in spec.fallbackDirs) {
      add(d, 'fallback');
    }
    final install = BuiltinDirs.load()[spec.kind];
    add(install, 'install');
    for (final d in ResourceLibrary.customDirs(spec)) {
      if (ResourceLibrary.isReadOnlyDir(spec, d)) continue;
      add(d, 'user');
    }
    return rows;
  }

  static List<ResourceLibraryItem> _entriesFor(
    ResourceLibrarySpec spec,
    AppLocalizations l,
    String? dir,
  ) {
    return ResourceLibrary.scan(spec, onlyDir: dir)
        .map((e) => ResourceLibraryItem(
              name: e.name,
              path: e.path,
              locked: e.isBuiltin || e.isFallback,
              group: e.group,
              // L-27（2026-12-21）：fallback 条目与内置同为只读来源，
              // 此前被标成「用户」误导（已随 locked 一起归类为内置）。
              subtitle:
                  '${(e.isBuiltin || e.isFallback) ? l.libShellSourceBuiltin : l.libShellSourceUser}'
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

  void _showMessage(String text, {NoticeLevel level = NoticeLevel.info}) {
    // 与全 App 一致：瞬时通知只投递 AppModel，由 NoticeHost 呈现。
    model.postNotice(text, level: level);
  }

  @override
  Future<void> onImportDir(BuildContext context) async {
    final picked = await AuraPathPickerDialog.show(
      context,
      title: l.libShellAddDirTitle,
      mode: ResourcePickMode.directory,
      memorySlot: 'library.${spec.kind}',
      // Android SAF 目录树没有真实路径：隐藏必然返回 null 的系统浏览，
      // 但保留手动输入/粘贴绝对路径与校验、确认。
      showNativeBrowse: !PlatformProfile.isAndroid,
    );
    if (!context.mounted) return;
    final trimmed = (picked ?? '').trim();
    if (trimmed.isEmpty) return;
    final result = ResourceLibrary.addDir(spec, trimmed);
    switch (result) {
      case ResourceDirMutation.changed:
        break; // 基类随后重扫；失败时不伪报成功。
      case ResourceDirMutation.unchanged || ResourceDirMutation.builtin:
        _showMessage(l.libShellDirAlreadyAdded);
        break;
      case ResourceDirMutation.failed:
        _showMessage(l.errIoFailed, level: NoticeLevel.error);
        break;
      case ResourceDirMutation.invalid:
        _showMessage(l.pathPickerErrDirNotExist,
            level: NoticeLevel.warning);
        break;
    }
  }

  @override
  Future<void> onImportFile(BuildContext context) async {
    final picked = await AuraPathPickerDialog.show(
      context,
      title: spec.displayName,
      prompt: spec.kind == 'ddc' ? l.ddcVdcPrompt : l.convIrPrompt,
      mode: ResourcePickMode.file,
      allowedExtensions: [
        for (final ext in spec.extensions)
          ext.startsWith('.') ? ext.substring(1) : ext,
      ],
      memorySlot: null, // 引擎加载成功后才由模型更新旧文件记忆槽。
      confirmLabel: spec.kind == 'ddc' ? l.ddcLoadVdc : l.convLoadIr,
    );
    if (!context.mounted) return;
    final path = (picked ?? '').trim();
    if (path.isEmpty) return;
    final entry = ResourceLibrary.entryForPath(
      path,
      spec: spec,
      source: 'import',
    );
    if (entry == null) {
      _showMessage(l.libShellSkipped(1), level: NoticeLevel.warning);
      return;
    }
    Navigator.of(context).pop(entry);
  }

  @override
  Future<void> onRemoveDir(BuildContext context, String path) async {
    final result = ResourceLibrary.removeDir(spec, path);
    if (!context.mounted) return;
    if (result == ResourceDirMutation.failed) {
      _showMessage(l.errIoFailed, level: NoticeLevel.error);
    } else if (result == ResourceDirMutation.builtin) {
      _showMessage(l.libShellDirAlreadyAdded);
    }
  }

  @override
  Future<bool> onSelectItem(
    BuildContext context,
    ResourceLibraryItem item,
  ) async {
    // 点击发生在当前已构建的条目上；只复核该文件本身，避免大库点击时
    // 重新扫描全部目录。找不到时返回 false，由基类重扫清理。
    final hit = ResourceLibrary.entryForPath(
      item.path,
      spec: spec,
      source: 'import',
    );
    if (hit == null) {
      _showMessage(l.pathPickerErrFileNotExist,
          level: NoticeLevel.warning);
      return false;
    }
    if (context.mounted) Navigator.of(context).pop(hit);
    return true;
  }

  @override
  void onOpenDir(String path) {
    PlatformAdapters.instance.shell.openPath(path);
  }
}
