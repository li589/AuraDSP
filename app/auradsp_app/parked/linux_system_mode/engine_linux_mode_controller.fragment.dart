// 停放碎片（2026-12-09 抽出，不接线，见同目录 README.md）。
// 原位置：lib/engine/audio_isolate_linux.dart（LinuxModeController）。
// 以下为取消时的原文节选：初始模式字段与 _applyModeInner 的
// system 分支。彼时该分支的全部工作就是拆采集、卸虚拟 sink、
// 回推未激活状态——「什么都不接」的空档。

// ---- 字段（原文） ----
//   String _mode = 'system';

// ---- _applyModeInner 的 switch 分支（原文） ----
//         case 'system':
//         default:
//           _service.unloadVirtualSink();
//           _mode = 'system';
//           _detachCapture(restoreSaved: true);
//           _send(_statusEvent(active: false));
//           break;

// ---- 相关的旧仲裁语义（原文注释，已被用户源优先取代） ----
// _attachCapture 挂采集时保存并顶替当前用户源
// （_savedSource = current; // 切回 system 时恢复（测试源等）），
// 切回 system 模式 detach 时才恢复——测试页因此只能在 system
// 模式下发声。2026-12-09 起改为用户源优先：见活代码
// LinuxModeController.userSourceStarted/userSourceStopped。
