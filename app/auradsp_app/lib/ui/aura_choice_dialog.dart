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
 *   - 点背景/返回键能否关闭可选（[blocking]）。两种模式都是模态路由：弹框
 *     在台上时背景一律不可交互（showDialog 的遮罩吞掉背景点击/滚动）。
 *     区别只在屏障与返回键——blocking=true 时点背景、ESC/返回键都不关闭，
 *     用户必须点一个按钮；blocking=false 时点背景或返回键关闭，返回 null。
 *     （APP3-06 / NEW-15，2026-12-28：此处原先写「非阻塞时不拦背景、可先
 *     去看别处稍后回来点」，与实现不符，已改成与实现一致；真要后台可交互
 *     的非模态形态须另立项，不要靠这里的 blocking=false。）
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
 * 可被屏障/返回键关闭（仍是模态）：showAuraChoiceDialog(..., blocking: false)。
 * 返回值是「用户点的按钮 value」；blocking=false 时点背景/ESC 关闭则返回 null。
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
/// [blocking] 只决定屏障与返回键能否关闭弹框；两种模式都是模态 `showDialog`，
/// 弹框在台上时背景不可交互（APP3-06）。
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
