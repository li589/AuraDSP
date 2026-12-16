/// 通用通知模型（2026-11-09 通知组件化）。
///
/// 全 app 的瞬时通知统一经 AppModel.postNotice 投递、由 shell 的
/// NoticeHost 渲染为底部提醒框。此前通知散落在各页面自行
/// ScaffoldMessenger.showSnackBar（26 处），样式/时长/图标各行其是；
/// 收口后投递方只给文案与等级，呈现只有 NoticeHost 一处。
library;

/// 通知等级：决定提醒框的图标与色调（与引擎事件通道的
/// guard=warning / error=error / info=accent 口径一致）。
enum NoticeLevel { info, warning, error }

/// 一条待渲染通知。text 为已本地化文案（投递方负责本地化，
/// 与既有 lastInfo 通道的口径一致）；引擎原始错误串不走本类，
/// 仍走 lastEngineError 通道在呈现层本地化（B-2）。
///
/// 2026-12-17：新增可选 [actionLabel] / [onAction]（如「撤销」）。
/// UX 批引入的 2 处撤销入口（查找替换 / 插入片段）用 SnackBarAction
/// 绕过了 NoticeHost 的唯一呈现点（被「全仓 showSnackBar 只许出现在
/// NoticeHost」契约测试判红）——这里给通用通知补上动作能力，投递方
/// 仍只走 `AppModel.postNotice`。
class AppNotice {
  final String text;
  final NoticeLevel level;
  final String? actionLabel;
  final void Function()? onAction;
  const AppNotice(this.text, this.level, {this.actionLabel, this.onAction});
}
