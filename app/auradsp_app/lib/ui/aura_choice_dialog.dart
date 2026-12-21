/*
 * aura_choice_dialog.dart — 基础「需要用户选择」的模态框（2026-12-10）
 *
 * 定位：全应用可复用的最小选择框。区别于 NoticeHost 的瞬时提醒（自动消失、
 * 无需交互），本控件是**常驻**的——用户必须点一个按钮才关闭，且默认点背景
 * 不关闭（barrierDismissible=false），确保「要用户拿主意」的语义不被误触跳过。
 *
 * 设计口径（业主 2026-12-10 对预检超时弹框的要求，抽成本基础控件）：
 *   - 屏幕居中弹出（Dialog 默认即居中）；
 *   - 需要用户选择，不自动消失；
 *   - 是否阻塞 UI 可选：blocking=true 时用模态遮罩吞掉背景点击/滚动
 *     （用户必须先处理）；blocking=false 时仍居中显示但不拦背景，
 *     用户可先去看别处、稍后回来点按钮。
 *
 * 用法（阻塞式，等用户选，返回所选按钮的 value）：
 *   final choice = await showAuraChoiceDialog<bool>(
 *     context: context,
 *     title: '插件预检超时',
 *     message: '该插件 3 秒内未返回信息，可能初始化卡住。仍要尝试加载吗？',
 *     actions: [
 *       AuraChoiceAction(label: '取消', value: false),
 *       AuraChoiceAction(label: '仍要尝试', value: true, primary: true),
 *     ],
 *   );
 *
 * 非阻塞式（不拦背景）：showAuraChoiceDialog(..., blocking: false)。
 * 无论如何返回值都是「用户最后点的按钮 value」，点背景/ESC 视 blocking 而定。
 */
import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/theme.dart';
import 'aura_dialog.dart';

/// 一个选择项：label 是按钮文案，value 是选中后返回给调用方的值。
/// primary=true 用强调色描边/填充，标记「推荐/主操作」。
class AuraChoiceAction<T> {
  final String label;
  final T value;
  final bool primary;
  const AuraChoiceAction({
    required this.label,
    required this.value,
    this.primary = false,
  });
}

/// 显示基础选择框，返回用户选中按钮的 value；被屏障/ESC 关闭时返回 null
/// （非阻塞模式），阻塞模式点背景不关闭。
///
/// [onBlockedPop]：UX-LIB-43 拦截返回键时给轻提示——走宿主投递（如
/// `model.postNotice`，`NoticeHost` 呈现）。2026-12-17：不再在对话框内自行
/// `ScaffoldMessenger.showSnackBar`（契约「全仓 showSnackBar 只许出现在
/// NoticeHost」）；未传则静默拦截。
Future<T?> showAuraChoiceDialog<T>({
  required BuildContext context,
  required String title,
  String? message,
  required List<AuraChoiceAction<T>> actions,
  bool blocking = true,
  IconData? icon,
  void Function()? onBlockedPop,
}) {
  return showDialog<T>(
    context: context,
    // 非阻塞：允许点背景关闭（得到 null）；阻塞：必须点按钮。
    barrierDismissible: !blocking,
    builder: (ctx) {
      final p = paletteOf(ctx);
      return PopScope(
        // 阻塞模式下连系统返回键也拦下，确保「不自动消失」。
        canPop: !blocking,
        // UX-LIB-43：拦截返回时给轻提示，不让用户以为按键失灵。
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && blocking) {
            onBlockedPop?.call();
          }
        },
        child: AuraDialogConstraints(
          maxWidth: 440,
          maxHeight: 320,
          child: AlertDialog(
            backgroundColor: p.panel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AuraRadius.md),
              side: BorderSide(color: p.hairline),
            ),
            titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
            contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            title: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, color: p.warning, size: 20),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: p.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            content: (message == null || message.isEmpty)
                ? null
                : Text(
                    message,
                    style: TextStyle(color: p.textDim, fontSize: 13, height: 1.5),
                  ),
            // UX-LIB-43：窄屏/多按钮时 actions 竖排，避免长 label 溢出。
            actionsOverflowDirection: VerticalDirection.down,
            actions: [
              for (final a in actions)
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(a.value),
                  style: TextButton.styleFrom(
                    foregroundColor: a.primary ? p.accent : p.textDim,
                    backgroundColor: a.primary
                        ? p.accent.withValues(alpha: 0.12)
                        : null,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AuraRadius.sm),
                    ),
                  ),
                  child: Text(
                    a.label,
                    style: TextStyle(
                      fontWeight: a.primary ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
