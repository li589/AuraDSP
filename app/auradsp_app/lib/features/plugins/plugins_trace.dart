// part of plugins_page.dart —— 插件页手写控件的录制接入（UI 录制 S2，2026-12-13）。
part of '../plugins_page.dart';

/// 插件页专用的 [AuraTracedAction]：section 固定为 plugins（生成器据此在
/// 回放时切到插件页）。给「回调不带 context」的手写控件——Material 按钮、
/// DropdownButton——补录制；id 写一次即可，ValueKey 由它自己挂。
///
/// 有 context 的手写控件（InkWell / GestureDetector 作根）不用它，直接在
/// 自己的 build 里上报，见 _SlotTab、_BundleHeader、_FilterPill。
class _PlugTraced extends AuraTracedAction {
  const _PlugTraced({
    required super.id,
    super.widget,
    super.label,
    required super.builder,
  }) : super(section: 'plugins');
}
