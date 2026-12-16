/*
 * liveprog_console_panel.dart — EEL2 控制台与诊断输出面板
 */
import 'package:material_ui/material_ui.dart';

import '../../../core/design.dart';
import '../../../core/state.dart';
import '../../../core/theme.dart';
import '../../../core/ui_helpers.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../eel_editor_support.dart';

/// APP2-60: 只有 st==1 且无错误文本才算成功；未知状态不冒充成功。
String lpConsoleState(int st, String? err) {
  if (st < 0 || err != null) return 'error';
  if (st == 1) return 'ok';
  return 'idle';
}

class LiveprogConsolePanel extends StatefulWidget {
  final AppModel model;
  final bool isCompiling;
  final Map<int, EelSliderMeta> activeSliders;
  final List<EelLintIssue> issues;
  final void Function(int line) onGotoLine;
  final VoidCallback onClose;

  /// UX-LIB-01：当前编辑目标（立体声/多声道）的状态三元组。页面按目标
  /// 传入；缺省回落立体声字段（旧调用方兼容）。此前恒读立体声，MC 编译
  /// 失败时控制台显示旧状态、用户误以为成功。
  final int? status;
  final String? error;
  final int? compileMs;

  const LiveprogConsolePanel({
    super.key,
    required this.model,
    required this.isCompiling,
    required this.activeSliders,
    required this.issues,
    required this.onGotoLine,
    required this.onClose,
    this.status,
    this.error,
    this.compileMs,
  });

  @override
  State<LiveprogConsolePanel> createState() => _LiveprogConsolePanelState();
}

class _LiveprogConsolePanelState extends State<LiveprogConsolePanel> {
  bool _cleared = false;

  @override
  void didUpdateWidget(covariant LiveprogConsolePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isCompiling && !oldWidget.isCompiling) {
      // 重新编译时自动唤醒输出
      _cleared = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = AppLocalizations.of(context)!;
    final m = widget.model;

    final st = widget.status ?? m.lpStatus;
    final err = widget.error ?? m.lpError;
    final compileMs = widget.compileMs ?? m.lpCompileMs;
    final consoleState = lpConsoleState(st, err);
    final hasErr = consoleState == 'error';
    final statusColor = widget.isCompiling
        ? p.accent
        : (hasErr ? p.error : (st == 1 ? p.success : p.textDim));

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AuraSpace.sm),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 420;
              final actions = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.cleaning_services_rounded, size: 13),
                    padding: EdgeInsets.zero,
                    constraints: BoxConstraints.tightFor(
                      width: context.touchTargetAtLeast(28),
                      height: context.touchTargetAtLeast(28),
                    ),
                    tooltip: l.lpConsoleClear,
                    onPressed: () => setState(() => _cleared = true),
                  ),
                  const SizedBox(width: AuraSpace.xs),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 13),
                    padding: EdgeInsets.zero,
                    constraints: BoxConstraints.tightFor(
                      width: context.touchTargetAtLeast(28),
                      height: context.touchTargetAtLeast(28),
                    ),
                    tooltip: l.dlgClose,
                    onPressed: widget.onClose,
                  ),
                ],
              );
              final metrics = Text(
                '${m.engineRate}Hz · ${compileMs >= 0 ? '${compileMs}ms' : '0ms'}',
                textAlign: TextAlign.right,
                style: monoOf(p, size: 10, color: p.textDim),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              );

              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.terminal_rounded,
                          size: 14,
                          color: statusColor,
                        ),
                        const SizedBox(width: AuraSpace.xs),
                        Expanded(
                          child: Text(
                            l.lpConsole,
                            style: monoOf(p, size: 11, color: statusColor),
                          ),
                        ),
                        actions,
                      ],
                    ),
                    metrics,
                  ],
                );
              }

              return Row(
                children: [
                  Icon(Icons.terminal_rounded, size: 14, color: statusColor),
                  const SizedBox(width: AuraSpace.xs),
                  Expanded(
                    child: Text(
                      l.lpConsole,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoOf(p, size: 11, color: statusColor),
                    ),
                  ),
                  const SizedBox(width: AuraSpace.xs),
                  metrics,
                  const SizedBox(width: AuraSpace.xs),
                  actions,
                ],
              );
            },
          ),
          const SizedBox(height: AuraSpace.xs),
          Divider(color: p.hairline, height: 1),
          const SizedBox(height: AuraSpace.xs),
          if (_cleared)
            Text(
              '> ${l.libConsoleCleared}',
              style: monoOf(p, size: 10.5, color: p.textDim),
            )
          else if (widget.isCompiling)
            Text(
              '> ${l.lpCompilingScript}',
              style: monoOf(p, size: 11, color: p.accent),
            )
          else if (hasErr) ...[
            Text(
              '> ${l.libConsoleErrorExit(st)}',
              style: monoOf(p, size: 11, color: p.error),
            ),
            const SizedBox(height: 2),
            SelectableText(err ?? l.lpStatusError,
                style: monoOf(p, size: 11, color: p.error)),
          ] else if (consoleState == 'idle')
            Text(
              '> ${l.lpStatusIdle}',
              style: monoOf(p, size: 11, color: p.textDim),
            )
          else ...[
            Text(
              '> ${l.libConsoleOk}',
              style: monoOf(p, size: 11, color: p.success),
            ),
            if (widget.activeSliders.isNotEmpty)
              Text(
                '> ${l.libConsoleSlidersBound(widget.activeSliders.keys.map((k) => 'slider$k').join(', '))}',
                style: monoOf(p, size: 10.5, color: p.textDim),
              ),
          ],
          if (widget.issues.isNotEmpty) ...[
            const SizedBox(height: AuraSpace.xs),
            for (final issue in widget.issues)
              InkWell(
                onTap: issue.line > 0
                    ? () => widget.onGotoLine(issue.line)
                    : null,
                child: Container(
                  constraints: BoxConstraints(
                    minHeight: context.touchTargetAtLeast(18),
                  ),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 11,
                        color: p.warning,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          issue.line > 0
                              ? l.lpIssueAt(issue.line, issue.message)
                              : issue.message,
                          style: captionOf(p, color: p.warning),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
