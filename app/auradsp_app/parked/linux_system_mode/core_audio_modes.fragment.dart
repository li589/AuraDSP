// 停放碎片（2026-12-09 抽出，不接线，见同目录 README.md）。
// 原位置：lib/core/audio_modes.dart（AudioModes）。取消时的原文：

// ---- 模式集与默认（原文） ----
//   static const List<String> linux = ['system', 'virtual', 'driver'];
//   static const Map<String, String> defaults = {
//     ...
//     'linux': 'system',
//     ...
//   };

// ---- categoryForMode 的归类（原文） ----
//       case 'system':
//       case 'virtual':
//       case 'driver':
//         return categoryPlatform;

// 取消后：linux = ['virtual', 'driver']，默认 'virtual'；
// 存量 'system' 值经 AudioModes.normalize 归一（业主裁定不做
// 旧配置兼容，软件未发布、无存量用户）。
