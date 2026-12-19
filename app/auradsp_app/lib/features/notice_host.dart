/*
 * notice_host.dart — 通用通知宿主（底部提醒框，2026-11-09 组件化）。
 *
 * 全 app 瞬时通知的唯一呈现点：监听 AppModel.eventSeq，逐条消费
 *   1) 引擎事件一次性字段（lastGuard / lastEngineError / lastInfo，
 *      本组件的前身 EventBanner 的原有通道，含 B-2 呈现层本地化）；
 *   2) 通用通知队列（AppModel.postNotice，各页面/状态层投递）。
 * 每次 eventSeq 自增恰好触发一次消费，与父级重建彻底解钩（2026-10-18
 * UI 排查结论）；队列保证同帧连发不互相吞掉，逐条排队呈现。
 * 投递方禁止再自行 ScaffoldMessenger.showSnackBar（契约测试钉死）。
 */
import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/engine_error_map.dart';
import '../core/notice.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';

class NoticeHost extends StatefulWidget {
  final AppModel model;
  const NoticeHost({super.key, required this.model});

  @override
  State<NoticeHost> createState() => _NoticeHostState();
}

class _NoticeHostState extends State<NoticeHost> {
  @override
  void initState() {
    super.initState();
    widget.model.eventSeq.addListener(_onEvent);
  }

  @override
  void dispose() {
    widget.model.eventSeq.removeListener(_onEvent);
    super.dispose();
  }

  void _onEvent() {
    if (widget.model.eventSeq.value == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
  }

  void _drain() {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return; // 无处呈现时不消费，事件保留
    final model = widget.model;
    final p = paletteOf(context);

    // 1) 引擎事件一次性字段（优先消费，行为与 EventBanner 时代一致）：
    //    读取即清空，杜绝后续操作重复唤起。全面复审 S1（UI-9）：
    //    每帧只消费优先级最高的一个字段，其余保留到下一帧逐个呈
    //    现——旧实现三字段一次性全清、同帧并发的两条只呈一条。
    final guard = model.lastGuard;
    final err = model.lastEngineError;
    final info = model.lastInfo;
    if (guard != null || err != null || info != null) {
      final String rawText;
      final bool isError;
      final bool isInfo;
      if (guard != null) {
        model.clearLastGuard();
        rawText = guard.message;
        isError = false;
        isInfo = false;
      } else if (err != null) {
        model.clearLastEngineError();
        rawText = err;
        isError = true;
        isInfo = false;
      } else {
        model.clearLastInfo();
        rawText = info ?? '';
        isError = false;
        isInfo = true;
      }
      // B-2（D2）：引擎错误展示层本地化 + 脱敏（guard/error 来自引擎；
      // info 为 Dart 侧已本地化文案，原样透传）。detail 在此丢弃；
      // 原始串已由 state.dart 消费点 dbgLog 保留。
      final text = isInfo ? rawText : localizeEngineError(rawText, l10nOf(context));
      if (text.isNotEmpty) {
        _show(
          messenger,
          p,
          text,
          isError
              ? Icons.error_outline
              : (isInfo ? Icons.info_outline : Icons.report_outlined),
          isError ? p.error : (isInfo ? p.accent : p.warning),
          isError
              ? NoticeLevel.error
              : (isInfo ? NoticeLevel.info : NoticeLevel.warning),
        );
      }
    } else {
      // 2) 通用通知队列：逐条消费（文案已本地化，不再过引擎本地化）。
      final notice = model.takeNotice();
      if (notice != null && notice.text.isNotEmpty) {
        final (icon, tint) = switch (notice.level) {
          NoticeLevel.error => (Icons.error_outline, p.error),
          NoticeLevel.warning => (Icons.report_outlined, p.warning),
          NoticeLevel.info => (Icons.info_outline, p.accent),
        };
        _show(messenger, p, notice.text, icon, tint, notice.level,
            actionLabel: notice.actionLabel, onAction: notice.onAction);
      }
    }

    // 队列/一次性字段还有积压 → 下一帧继续消费，逐条呈现不吞条。
    if (model.hasPendingNotice ||
        model.lastGuard != null ||
        model.lastEngineError != null ||
        model.lastInfo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
    }
  }

  void _show(ScaffoldMessengerState messenger, AuraPalette p, String text,
      IconData icon, Color tint, NoticeLevel level,
      {String? actionLabel, void Function()? onAction}) {
    // UX-SHELL-35：时长按级别与长度（长错误读得完）；floating + 底部
    // 留白避开窄屏底栏电源开关；宽屏限宽居中不横贯整窗。
    final seconds = switch (level) {
      NoticeLevel.info => 4,
      NoticeLevel.warning => 6,
      NoticeLevel.error => (6 + text.length ~/ 18).clamp(8, 15),
    };
    final narrow = context.isMobile;
    // SnackBar 的 width 与 margin 不可同用（material 断言，宽屏必崩）；
    // 宽屏限宽 560 改由左右 margin 居中实现，效果等价。
    final screenW = MediaQuery.sizeOf(context).width;
    final side = narrow
        ? AuraSpace.md
        : ((screenW - 560) / 2).clamp(AuraSpace.md, double.infinity);
    messenger.showSnackBar(SnackBar(
      showCloseIcon: true,
      closeIconColor: p.textDim,
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(
        side,
        0,
        side,
        narrow ? 76 : AuraSpace.md,
      ),
      content: Row(
        children: [
          Icon(icon, size: 18, color: tint),
          const SizedBox(width: AuraSpace.md),
          Expanded(
            child: Text(text,
                style: TextStyle(color: p.text, fontSize: 13, height: 1.45)),
          ),
        ],
      ),
      // 2026-12-17：可选动作（如「撤销」）——投递方仍只走 postNotice，
      // 动作按钮由 NoticeHost 统一渲染（SnackBarAction）。
      action: (actionLabel != null && onAction != null)
          ? SnackBarAction(
              label: actionLabel,
              textColor: tint,
              onPressed: onAction,
            )
          : null,
      duration: Duration(seconds: seconds),
    ));
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
