/*
 * liveprog_library_dialog.dart — Liveprog EEL2 脚本库对话框。
 *
 * 业主口径（2026-12-15 晚）：与 VDC / 卷积共用同一套视觉结构
 * （基类 ui/resource_library_shell.dart），差异：
 *   * 标题就叫「EEL2 脚本库」（不再带「与外部目录管理」）
 *   * 不显示「脚本目录」小节标题（基类可选开关）
 *   * 显示「脚本列表」条目小节标题
 *   * 启用「保存当前」：保留名称输入框 + 底部「保存当前」按钮
 *   * 目录是单选筛选器（点目录 → 只列该目录脚本）
 * 底部固定一行：[保存当前] [导入目录] …… [关闭]。
 *
 * 业务保留：脏代码确认、重名覆盖确认、重命名、删除、安装内置目录只读。
 */
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/design.dart';
import '../../../core/error_sink.dart';
import '../../../core/notice.dart';
import '../../../core/path_memory.dart';
import '../../../core/state.dart';
import '../../../core/theme.dart';
import '../../../core/ui_helpers.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../../../platform/adapters.dart';
import '../../../ui/path_picker_dialog.dart';
import '../../../ui/resource_library_shell.dart';
import '../liveprog_library.dart';

class LiveprogLibraryDialog extends StatefulWidget {
  final AppModel model;
  final String currentCode;
  final bool isCodeDirty;
  final void Function(String scriptText, String scriptName) onSelectScript;

  /// UX-LIB-40：「保存当前」成功后回调，页面据此更新未保存判定基线。
  final VoidCallback? onSavedCurrent;

  const LiveprogLibraryDialog({
    super.key,
    required this.model,
    required this.currentCode,
    required this.isCodeDirty,
    required this.onSelectScript,
    this.onSavedCurrent,
  });

  static Future<void> show(
    BuildContext context, {
    required AppModel model,
    required String currentCode,
    required bool isCodeDirty,
    required void Function(String scriptText, String scriptName) onSelectScript,
    VoidCallback? onSavedCurrent,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => LiveprogLibraryDialog(
        model: model,
        currentCode: currentCode,
        isCodeDirty: isCodeDirty,
        onSelectScript: onSelectScript,
        onSavedCurrent: onSavedCurrent,
      ),
    );
  }

  /// 统一的重名覆盖提醒对话框
  static Future<bool> confirmOverwrite(
    BuildContext context,
    String fileName,
  ) async {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AuraRadius.md),
          side: BorderSide(color: p.hairline),
        ),
        title: Text(l.lpFileOverwriteConfirmTitle, style: sectionOf(p)),
        content: Text(
          l.lpFileOverwriteConfirmBody(fileName),
          style: labelOf(p),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.dlgCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: p.warning),
            child: Text(l.lpFileOverwriteConfirmAction),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  State<LiveprogLibraryDialog> createState() => _LiveprogLibraryDialogState();
}

class _LiveprogLibraryDialogState extends State<LiveprogLibraryDialog> {
  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    return _LiveprogShell(
      model: widget.model,
      currentCode: widget.currentCode,
      isCodeDirty: widget.isCodeDirty,
      onSelectScript: widget.onSelectScript,
      onSavedCurrent: widget.onSavedCurrent,
      confirmOverwrite: LiveprogLibraryDialog.confirmOverwrite,
      l10n: l,
    );
  }
}

/// 继承通用基类的 EEL2 子类。
class _LiveprogShell extends ResourceLibraryShell {
  _LiveprogShell({
    required this.model,
    required this.currentCode,
    required bool isCodeDirty,
    required this.onSelectScript,
    required this.confirmOverwrite,
    required AppLocalizations l10n,
    this.onSavedCurrent,
  }) : _dirtyFlag = <bool>[isCodeDirty],
       super(
          l: l10n,
          title: l10n.lpLibDialogTitle,
          dirsProvider: () => _dirsFor(model),
          entriesProvider: (dir) => _loadEntriesOf(model, dir, l10n),
          showDirSectionTitle: false,
          showEntriesSectionTitle: true,
          entriesSectionTitle: l10n.lpLibScriptList,
          enableSaveCurrent: true,
          saveButtonLabel: l10n.lpLibSaveCurrent,
          importDirLabel: l10n.libShellImportDir,
          closeLabel: l10n.dlgClose,
          emptyHint: l10n.lpLibraryEmpty,
          maxWidth: 680,
          maxHeight: 520,
          filterEntriesByDir: true,
        );

  final AppModel model;
  final String currentCode;

  /// M-25（2026-12-21）：可变状态——「保存当前」成功（onSavedCurrent 回调
  /// 已把页面基线更新）后置 false，紧接着选别的脚本不再弹放弃确认。
  /// 用单元素列表承载：本类是 StatelessWidget 子类（@immutable），不能有
  /// 非 final 字段。
  final List<bool> _dirtyFlag;
  bool get isCodeDirty => _dirtyFlag.first;
  set isCodeDirty(bool v) => _dirtyFlag[0] = v;
  final void Function(String scriptText, String scriptName) onSelectScript;
  final Future<bool> Function(BuildContext, String) confirmOverwrite;
  final VoidCallback? onSavedCurrent;

  /// 目录行：系统初始（Local 库）+ 安装内置 + 用户外部。
  static List<ResourceDirEntry> _dirsFor(AppModel model) {
    final rows = <ResourceDirEntry>[
      ResourceDirEntry(path: LiveprogLibrary.dir, kind: 'system'),
    ];
    final install = model.installBuiltinDir('liveprog');
    if (install != null && install.isNotEmpty) {
      rows.add(ResourceDirEntry(path: install, kind: 'install'));
    }
    for (final d in model.config.customScriptDirs) {
      rows.add(ResourceDirEntry(path: d, kind: 'user'));
    }
    return rows;
  }

  String? _installDirOf() => model.installBuiltinDir('liveprog');

  static String _statSuffix(String path) {
    try {
      final st = File(path).statSync();
      if (st.type == FileSystemEntityType.notFound) return '';
      final d = st.modified;
      final date =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final kb = (st.size / 1024).toStringAsFixed(1);
      return ' · $kb KB · $date';
    } catch (e) {
      // swallow: 文件 stat 失败按空后缀展示（目录/权限异常不应打断库列表）
      return '';
    }
  }

  /// 异步加载某目录的脚本（基类 entriesProvider 契约）。
  /// 静态实现：构造初始化列表里引用实例方法会报错。
  static Future<({List<ResourceLibraryItem> items, int skipped})>
      _loadEntriesOf(AppModel model, String? dir, AppLocalizations l) async {
    final target = dir ?? LiveprogLibrary.dir;
    final isDefault = target == LiveprogLibrary.dir;
    final folderName = isDefault
        ? 'Local'
        : (Directory(target)
                  .uri
                  .pathSegments
                  .where((s) => s.isNotEmpty)
                  .lastOrNull ??
              target);
    final scripts = await LiveprogLibrary.listDirAsync(
      target,
      isExternal: !isDefault,
      folderName: folderName,
    );
    final installDir = model.installBuiltinDir('liveprog');
    final readOnlyDir = installDir != null && target == installDir;
    return (
      items: scripts
          .map((s) => ResourceLibraryItem(
                name: s.name,
                path: s.path,
                locked: readOnlyDir,
                // UX-LIB-09：副标题补大小与修改日期。
                subtitle:
                    '${s.isExternal ? l.lpLibUserDir : l.lpLibLocalDir}'
                    '${_statSuffix(s.path)}',
              ))
          .toList(growable: false),
      skipped: LiveprogLibrary.lastSkipped,
    );
  }

  @override
  Future<void> onImportDir(BuildContext context) async {
    final l = l10nOf(context);
    final selected = await AuraPathPickerDialog.show(
      context,
      title: l.lpAddDir,
      mode: ResourcePickMode.directory,
      memorySlot: PathMemory.slotLiveprogAddDir,
    );
    if (!context.mounted) return;
    final trimmed = (selected ?? '').trim();
    if (trimmed.isEmpty) return;
    model.addCustomScriptDir(trimmed);
  }

  @override
  Future<void> onRemoveDir(BuildContext context, String path) async {
    model.removeCustomScriptDir(path);
  }

  @override
  Future<void> onSaveCurrent(BuildContext context, String name) async {
    final l = l10nOf(context);
    if (name.isEmpty) return;

    final fileName = LiveprogLibrary.normalizeScriptName(name);
    if (fileName == null) {
      model.postNotice(l.errIoFailed, level: NoticeLevel.error);
      return;
    }

    // 保存目标不得落安装内置目录（随包内容只读语义）
    final installDir = _installDirOf();
    final saved = PathMemory.rawDirFor(PathMemory.slotLiveprogSelectedDir);
    final targetDir = (saved != null &&
            saved != installDir &&
            (saved == LiveprogLibrary.dir ||
                ResourceGateShim.directoryExists(saved)))
        ? saved
        : LiveprogLibrary.dir;

    final destPath = '$targetDir${Platform.pathSeparator}$fileName';
    if (File(destPath).existsSync()) {
      final ok = await confirmOverwrite(context, fileName);
      if (!ok) return;
    }

    final written = LiveprogLibrary.save(fileName, currentCode, targetDir);
    if (written) {
      onSavedCurrent?.call();
      // M-25：刚保存的当前脚本不再算未保存改动。
      isCodeDirty = false;
      model.postNotice(l.lpSave);
    } else {
      model.postNotice(l.errIoFailed, level: NoticeLevel.error);
    }
  }

  @override
  void onSelectDir(String path) {
    PathMemory.setDir(PathMemory.slotLiveprogSelectedDir, path);
  }

  @override
  Future<bool> onSelectItem(
    BuildContext context,
    ResourceLibraryItem item,
  ) async {
    await _onSelectScript(context, item);
    return true;
  }

  @override
  void onOpenDir(String path) {
    PlatformAdapters.instance.shell.openPath(path);
  }

  Future<void> _onSelectScript(
    BuildContext context,
    ResourceLibraryItem item,
  ) async {
    final l = l10nOf(context);
    if (isCodeDirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final p = paletteOf(ctx);
          return AlertDialog(
            backgroundColor: p.panel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AuraRadius.md),
              side: BorderSide(color: p.hairline),
            ),
            title: Text(l.lpConfirmDiscardTitle, style: sectionOf(p)),
            content: Text(l.lpConfirmDiscardBody, style: labelOf(p)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l.dlgCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: FilledButton.styleFrom(backgroundColor: p.warning),
                child: Text(l.lpConfirmDiscardAction),
              ),
            ],
          );
        },
      );
      if (discard != true) return;
    }

    final content = await LiveprogLibrary.loadFromPath(item.path);
    if (content != null && context.mounted) {
      onSelectScript(content, item.name);
      Navigator.of(context).pop();
    }
  }
}

/// 目录存在性检查的轻量封装（与基类同口径）。
abstract final class ResourceGateShim {
  static bool directoryExists(String path) {
    try {
      return Directory(path).existsSync();
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }
}
