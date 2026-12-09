# 停放：Linux「系统」模式（system mode）

- 停放日期：2026-12-09
- 裁定：业主——全局音效器与「不接任何输入」的系统模式相悖，直接
  取消；代码不删除，抽出停放。计划书：
  `docs/20-执行/Linux系统模式取消与代码抽出计划-2026-12-09.md`
- 状态：**不接线**。本目录不在 `lib/` 内、不参与构建，
  `analysis_options.yaml` 已排除 `parked/**`。

## 这里有什么

按活代码原目录结构分工的四片碎片（均为取消时的原文）：

| 碎片 | 原位置 | 内容 |
| --- | --- | --- |
| `engine_linux_mode_controller.fragment.dart` | `lib/engine/audio_isolate_linux.dart` | isolate 模式分支（拆采集/卸虚拟 sink）与初始模式 |
| `core_audio_modes.fragment.dart` | `lib/core/audio_modes.dart` | 模式 id 注册、Linux 默认、范式归类 |
| `ui_settings.fragment.dart` | `lib/features/settings/` | 模式分段项与引擎信息卡标签 |
| `l10n.fragment.txt` | `lib/l10n/app_*.arb` | `linuxModeSystem` 三语键值与旧 `linuxModeHint` |

## 为什么只剩这点东西

引擎、输出实现（PulseAudio/ALSA）、测试源都是多模式共享的
基础设施，从来不是系统模式专属——真正专属它的只有这层薄壳，
这也是它被取消的原因之一。取消同时，测试源的仲裁已改为
「用户源优先、走当下选择」，不再依赖系统模式发声。

## 未来启用条件

若业主立项做本机播放，按登记项 **LNX-PLAYER-1**（见
`docs/30-审查/未决问题登记-2026-11-13.md`）执行：Win/Linux/
Android 三端统一设计一套本地播放，不再各平台各长一个模式。
届时本目录碎片只作历史参照，不直接回插（接口必已演进）。
