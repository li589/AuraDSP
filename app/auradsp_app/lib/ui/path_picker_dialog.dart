/*
 * path_picker_dialog.dart — 统一外部文件/路径选择对话框
 *
 * 统一所有外部文件（VDC、IR脉冲、AutoEq曲线、预设、脚本、插件目录）的输入与选择入口：
 * 1. 支持手动键入/粘贴绝对路径；
 * 2. 左下角提供标准文件夹/文件图标按钮，调用原生系统文件/文件夹管理器；
 * 3. 集成存在性检测、扩展名校验与 PathMemory 自动记忆；
 * 4. 统一 UI 样式，遵循 AuraDSP 设计系统。
 */
import '../core/io/resource_gate.dart';

import '../core/selection/resource_picker.dart';

import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/error_sink.dart';
import '../platform/adapters.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import '../platform/platform_profile.dart';
import 'aura_dialog.dart';

/// 选择模式唯一真相在 core；此处 re-export 方便既有 UI 调用点继续只 import 本文件。
export '../core/selection/resource_picker.dart' show ResourcePickMode;

class AuraPathPickerDialog extends StatefulWidget {
  final String title;
  final String? prompt;
  final String? initialPath;
  final ResourcePickMode mode;
  final List<String>? allowedExtensions;
  final String? memorySlot;
  final String? confirmLabel;

  /// 是否显示系统选择器按钮。Android 目录树无真实路径时可由调用方隐藏，
  /// 保留手输/粘贴绝对路径这一可用入口。
  final bool showNativeBrowse;

  /// 可选异步确认：返回 null 表示成功（关闭弹窗并返回路径），返回字符串
  /// 表示失败原因（弹窗保持打开、显示错误）。加载期间弹窗固定：不能点
  /// 背景/返回/取消/浏览关闭，确认按钮显示转圈。
  final Future<String?> Function(String path)? onConfirm;

  const AuraPathPickerDialog({
    super.key,
    required this.title,
    this.prompt,
    this.initialPath,
    this.mode = ResourcePickMode.file,
    this.allowedExtensions,
    this.memorySlot,
    this.confirmLabel,
    this.showNativeBrowse = true,
    this.onConfirm,
  });

  /// 静态辅助方法：显示弹窗并返回有效路径（用户取消或关闭返回 null）
  static Future<String?> show(
    BuildContext context, {
    required String title,
    String? prompt,
    String? initialPath,
    ResourcePickMode mode = ResourcePickMode.file,
    List<String>? allowedExtensions,
    String? memorySlot,
    String? confirmLabel,
    bool showNativeBrowse = true,
    Future<String?> Function(String path)? onConfirm,
  }) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AuraPathPickerDialog(
        title: title,
        prompt: prompt,
        initialPath: initialPath,
        mode: mode,
        allowedExtensions: allowedExtensions,
        memorySlot: memorySlot,
        confirmLabel: confirmLabel,
        showNativeBrowse: showNativeBrowse,
        onConfirm: onConfirm,
      ),
    );
  }

  @override
  State<AuraPathPickerDialog> createState() => _AuraPathPickerDialogState();
}

class _AuraPathPickerDialogState extends State<AuraPathPickerDialog> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _browsing = false;
  bool _submitting = false;

  /// 空扩展名表按「不过滤」处理（APP3-26：旧实现 .first 崩溃）。
  List<String>? get _extensions {
    final exts = widget.allowedExtensions;
    return (exts == null || exts.isEmpty) ? null : exts;
  }

  ResourcePicker get _picker => PlatformAdapters.instance.picker;

  @override
  void initState() {
    super.initState();
    final init =
        widget.initialPath ??
        (_picker.initialDirectory(widget.memorySlot) ?? '');
    _controller = TextEditingController(text: init);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openNativePicker() async {
    if (_browsing || _submitting) return; // 单飞：重复点击不并发开选择器
    setState(() => _browsing = true);
    try {
      final l = l10nOf(context);
      final picked = await _picker.browse(
        ResourcePickRequest(
          title: widget.title,
          prompt: widget.prompt,
          mode: widget.mode,
          allowedExtensions: _extensions,
          memorySlot: widget.memorySlot,
          confirmLabel: widget.mode == ResourcePickMode.directory
              ? (widget.confirmLabel ?? l.pathPickerSelectDir)
              : null,
        ),
      );
      // APP3-26：await 后先查 mounted 再碰 controller——选择器
      // 打开期间关框时 controller 已 dispose，旧顺序赋值即抛。
      if (!mounted || picked == null) return;
      _controller.text = picked;
      setState(() => _errorText = null);
    } catch (e) {
      // UX-LIB-42：浏览失败按因分类，不再一律报「文件不存在」。
      if (mounted) {
        setState(() => _errorText = l10nOf(context).libPathBrowseFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _browsing = false);
      } else {
        _browsing = false;
      }
    }
  }

  Future<void> _submit() async {
    if (_submitting || _browsing) return;
    final l = l10nOf(context);
    final path = _controller.text.trim();
    if (path.isEmpty) {
      setState(() => _errorText = l.pathPickerErrEmpty);
      return;
    }

    final issue = ResourcePicker.validate(
      path,
      mode: widget.mode,
      allowedExtensions: _extensions,
    );
    if (issue != ResourceIssue.ok) {
      setState(() => _errorText = _messageFor(issue));
      return;
    }

    final onConfirm = widget.onConfirm;
    if (onConfirm != null) {
      setState(() {
        _submitting = true;
        _errorText = null;
      });
      String? error;
      try {
        error = await onConfirm(path);
      } catch (e, st) {
        swallow(e, st);
        error = l.lpFileImportFailed;
      }
      if (!mounted) return;
      if (error != null) {
        setState(() {
          _submitting = false;
          _errorText = error;
        });
        return;
      }
      if (widget.memorySlot != null) {
        _picker.remember(widget.memorySlot!, path, mode: widget.mode);
      }
      Navigator.of(context).pop(path);
      return;
    }

    if (widget.memorySlot != null) {
      _picker.remember(widget.memorySlot!, path, mode: widget.mode);
    }

    Navigator.of(context).pop(path);
  }

  String _messageFor(ResourceIssue issue) {
    final l = l10nOf(context);
    if (issue == ResourceIssue.badExtension) {
      return l.pathPickerErrFormat((_extensions ?? const []).join(', '));
    }
    return widget.mode == ResourcePickMode.directory
        ? l.pathPickerErrDirNotExist
        : l.pathPickerErrFileNotExist;
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    final String defaultHint = widget.mode == ResourcePickMode.directory
        ? PlatformProfile.pathPlaceholder(directory: true)
        : PlatformProfile.pathPlaceholder(
            directory: false,
            extension: _extensions?.first,
          );

    final dialog = AlertDialog(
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
        AuraSpace.sm,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: AuraSpace.md),
      actionsPadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.sm,
        AuraSpace.md,
        AuraSpace.md,
      ),
      title: Row(
        children: [
          Icon(
            widget.mode == ResourcePickMode.directory
                ? Icons.folder_rounded
                : Icons.insert_drive_file_rounded,
            size: 18,
            color: p.accent,
          ),
          const SizedBox(width: AuraSpace.xs),
          Expanded(
            child: Text(
              widget.title,
              style: sectionOf(p).copyWith(fontSize: 15),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: AuraDialogConstraints(
        maxWidth: 460,
        maxHeight: 520,
        child: SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.prompt != null) ...[
                Text(
                  widget.prompt!,
                  style: captionOf(p).copyWith(fontSize: 12),
                ),
                const SizedBox(height: AuraSpace.sm),
              ],
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (context, value, _) {
                  return TextField(
                        autofocus: true,
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.done,
                        autocorrect: false,
                        enableSuggestions: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                    controller: _controller,
                    enabled: !_submitting,
                    style: monoOf(p, size: 12),
                    onChanged: (_) {
                      if (_errorText != null) {
                        setState(() => _errorText = null);
                      }
                    },
                    onSubmitted: (_) {
                      if (!_submitting) _submit();
                    },
                    decoration: InputDecoration(
                      hintText: defaultHint,
                      hintStyle: captionOf(p)
                          .copyWith(color: p.textDim.withValues(alpha: 0.5)),
                      filled: true,
                      fillColor: p.panelRaised,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        borderSide: BorderSide(color: p.hairline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        borderSide: BorderSide(color: p.hairline),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        borderSide: BorderSide(color: p.accent, width: 1.2),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      suffixIcon: value.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded, size: 15),
                              tooltip: l.pathPickerClear,
                              onPressed: _submitting
                                  ? null
                                  : () {
                                      _controller.clear();
                                      if (_errorText != null) {
                                        setState(() => _errorText = null);
                                      }
                                    },
                            )
                          : null,
                    ),
                  );
                },
              ),
              if (_extensions != null) ...[
                const SizedBox(height: AuraSpace.xxs),
                Text(
                  l.pathPickerSupported(
                    _extensions!.map((e) => '*.$e').join(', '),
                  ),
                  style: captionOf(p)
                      .copyWith(fontSize: 10.5, color: p.textDim),
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: AuraSpace.xs),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 13,
                      color: p.warning,
                    ),
                    const SizedBox(width: AuraSpace.xxs),
                    Expanded(
                      child: Text(
                        _errorText!,
                        style: captionOf(
                          p,
                          color: p.warning,
                        ).copyWith(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ],
            ],
            ),
          ),
        ),
      ),
      actions: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AuraSpace.xs,
          runSpacing: AuraSpace.xs,
          children: [
            // 左下角：系统文件/文件夹选择按钮（不支持原生目录选择时隐藏，
            // 右侧手输路径与确认按钮仍可用）。
            if (widget.showNativeBrowse)
              OutlinedButton.icon(
                icon: Icon(
                  widget.mode == ResourcePickMode.directory
                      ? Icons.folder_open_rounded
                      : Icons.file_open_rounded,
                  size: 15,
                ),
                label: Text(l.pathPickerBrowse),
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.accent,
                  side: BorderSide(color: p.accent.withValues(alpha: 0.4)),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AuraSpace.sm,
                    vertical: AuraSpace.xs,
                  ),
                ),
                onPressed: (_browsing || _submitting)
                    ? null
                    : _openNativePicker,
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: _submitting
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: Text(l.dlgCancel, style: labelOf(p)),
                ),
                const SizedBox(width: AuraSpace.xs),
                ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: p.accentContrast,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: AuraSpace.md,
                  vertical: AuraSpace.xs,
                ),
              ),
                  onPressed: (_submitting || _browsing) ? null : _submit,
                  child: _submitting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(widget.confirmLabel ?? l.pathPickerConfirm),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    return PopScope(canPop: !_submitting, child: dialog);
  }
}
